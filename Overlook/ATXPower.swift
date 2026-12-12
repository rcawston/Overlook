import SwiftUI

/// The GL-ATXPC driver returns a top-level power string and placeholder LEDs.
/// Other kvmd drivers only expose a power LED.
struct ATXState: Decodable, Equatable {
    let enabled: Bool
    let busy: Bool
    let poweredOn: Bool?

    private enum CodingKeys: String, CodingKey { case enabled, busy, power, leds }
    private struct LEDs: Decodable { let power: Bool? }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decode(Bool.self, forKey: .enabled)
        busy = try values.decode(Bool.self, forKey: .busy)
        if !enabled {
            poweredOn = nil
        } else if values.contains(.power) {
            if let value = try? values.decode(Bool.self, forKey: .power) {
                poweredOn = value
            } else {
                let text = try values.decodeIfPresent(String.self, forKey: .power)
                switch text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "on": poweredOn = true
                case "off": poweredOn = false
                default: poweredOn = nil
                }
            }
        } else {
            poweredOn = try values.decodeIfPresent(LEDs.self, forKey: .leds)?.power
        }
    }

    var description: String {
        if !enabled { return "ATX board unavailable" }
        if busy { return "ATX board busy" }
        switch poweredOn {
        case true: return "Board reports power on"
        case false: return "Board reports power off"
        case nil: return "Board power reading unknown"
        }
    }

    /// A board can report off while the PC is running. Button availability follows
    /// the board's readiness. Its power reading is shown to the person confirming.
    var readyForCommands: Bool { enabled && !busy }
}

enum ATXButton: String, CaseIterable, Identifiable {
    case power
    case reset
    case powerLong = "power_long"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .power: return "Press Power"
        case .reset: return "Restart"
        case .powerLong: return "Force Off"
        }
    }

    var detail: String {
        switch self {
        case .power: return "Short press. Starts the PC or lets its operating system handle the power button."
        case .reset: return "Presses the PC’s reset button. A running PC may restart immediately and lose unsaved work."
        case .powerLong: return "Long press. Forces the PC off and can cause data loss."
        }
    }
}

enum ATXError: Error {
    case rejected
    case httpStatus(Int)
}

/// One sheet is bound to the exact KVM session that opened it.
@MainActor
final class ATXPower: ObservableObject, Identifiable {
    let target: String
    @Published private(set) var state: ATXState?
    @Published private(set) var working = false
    @Published private(set) var message: String?
    private let read: () async throws -> ATXState
    private let press: (ATXButton) async throws -> Void
    private let isCurrent: () -> Bool
    private let pause: (Duration) async throws -> Void
    private var closed = false

    init(target: String, read: @escaping () async throws -> ATXState,
         press: @escaping (ATXButton) async throws -> Void, isCurrent: @escaping () -> Bool,
         pause: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.target = target
        self.read = read
        self.press = press
        self.isCurrent = isCurrent
        self.pause = pause
    }

    var active: Bool { !closed && isCurrent() }
    func close() { closed = true }

    var buttonsEnabled: Bool { active && !working && state?.readyForCommands == true }

    func refresh() async {
        guard active, !working else { return }
        working = true
        defer { working = false }
        message = nil
        do {
            state = try await read()
        } catch {
            state = nil
            message = "Couldn’t read ATX status. Check the board and KVM connection, then refresh."
        }
    }

    func pressConfirmed(_ button: ATXButton) async {
        guard buttonsEnabled, let previous = state else { return }
        working = true
        defer { working = false }
        message = nil
        // A short press can have the opposite effect if the PC changed state
        // while the confirmation was visible. Recheck before any write.
        do {
            let latest = try await read()
            guard active, !Task.isCancelled else { return }
            state = latest
            guard latest == previous, latest.readyForCommands else {
                message = "ATX status changed. No button was pressed. Check the status again."
                return
            }
        } catch {
            state = nil
            message = "Couldn’t verify ATX status. No button was pressed."
            return
        }

        do {
            try await press(button)
        } catch {
            // A missing reply does not tell us whether the hardware reacted.
            // Every failure requires an explicit refresh before another press.
            state = nil
            switch error {
            case ATXError.rejected:
                message = "The KVM rejected \(button.title). Check the board and refresh."
            case ATXError.httpStatus(let status):
                message = "The KVM returned HTTP \(status) for \(button.title). Check the PC and refresh before trying again."
            default:
                message = "No confirmation from the KVM. Check the PC before trying again. The command was sent only once."
            }
            return
        }
        guard active else { return }
        message = "The KVM accepted \(button.title). Check the video to confirm the PC responded."
        // Acknowledgement only means queued. Give the hardware pulse time to finish,
        // then poll status while busy. Never submit another click from this loop.
        state = nil
        do {
            try await pause(button == .powerLong ? .milliseconds(6700) : .milliseconds(900))
            for attempt in 0..<5 {
                guard active, !Task.isCancelled else { return }
                let latest = try await read()
                guard active else { return }
                state = latest
                if !latest.busy { return }
                if attempt < 4 { try await pause(.seconds(1)) }
            }
            message = "The KVM accepted \(button.title) and is still busy. Check the PC, then refresh."
        } catch {
            state = nil
            message = "The KVM accepted \(button.title), but its updated power state is unavailable. Check the PC, then refresh."
        }
    }
}

struct ATXPowerSheet: View {
    @ObservedObject var control: ATXPower
    @Environment(\.dismiss) private var dismiss
    @State private var confirmation: ATXButton?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeading(title: "Remote PC Power", symbol: "power", detail: control.target)
                .textSelection(.enabled)
            HStack(spacing: 8) {
                if control.working { ProgressView().controlSize(.small) }
                Text(control.working ? (control.message == nil ? "Contacting KVM…" : "Checking power status…") : control.state?.description ?? "Status unavailable")
                    .fontWeight(.medium)
                Spacer()
                Button { Task { await control.refresh() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(control.working)
            }
            .padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            if control.state?.enabled == false {
                Text("Check the GL-ATXPC board’s USB connection to the KVM, then refresh.")
                    .foregroundStyle(.secondary)
            } else if let state = control.state, state.readyForCommands, state.poweredOn == false {
                Text("If the PC is running, you can still use its hardware buttons. Check the remote screen before continuing.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(ATXButton.allCases) { button in
                Divider()
                HStack(spacing: 16) {
                    Text(button.detail)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(role: button == .power ? nil : .destructive) {
                        confirmation = button
                    } label: {
                        Text(button.title + "…").frame(width: 108)
                    }
                    .disabled(!control.buttonsEnabled)
                }
            }
            if let message = control.message {
                Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .task { await control.refresh() }
        .onDisappear { control.close() }
        .alert(item: $confirmation) { button in
            Alert(title: Text("\(button.title) on \(control.target)?"),
                  message: Text(button.detail),
                  primaryButton: .destructive(Text(button.title)) {
                      Task { await control.pressConfirmed(button) }
                  },
                  secondaryButton: .cancel())
        }
    }
}

import SwiftUI

@MainActor
final class InputSourceSwitcher: ObservableObject {
    enum Notice: Hashable, Identifiable {
        case confirmSwitch(Int)
        case failure(String)

        var id: Self { self }
    }

    @Published private(set) var activePort: Int?
    @Published private(set) var isSwitching = false
    @Published private(set) var switchingTo: Int?
    @Published private(set) var noHDMISignal = false
    @Published var portNames: [String?] = []
    @Published var notice: Notice?

    @Published private var videoLinks: [Bool] = []

    var ports: Range<Int> { videoLinks.indices }

    var supportsSwitching: Bool {
        guard let activePort else { return false }
        return ports.count > 1 && ports.contains(activePort)
    }

    private var hdmiSignal: Bool?
    private var signalDebounce: Task<Void, Never>?
    private var transition: Task<Void, Never>?
    private var client: GLKVMClient?
    private var discovery: Task<Void, Never>?
    private var switchTask: Task<Void, Never>?
    private var eventRevision = 0

    var hasVideoActivity: () -> Bool = { false }
    var isMenuOpen = false

    func displayName(for port: Int) -> String {
        guard portNames.indices.contains(port),
              let name = portNames[port]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return "Port \(port + 1)" }
        return name
    }

    func connect(_ client: GLKVMClient?) {
        discovery?.cancel()
        switchTask?.cancel()
        transition?.cancel()
        signalDebounce?.cancel()
        switchingTo = nil
        noHDMISignal = false
        hdmiSignal = nil
        videoLinks = []
        portNames = []
        activePort = nil
        notice = nil
        isSwitching = false

        self.client = client

        guard let client else { return }

        discovery = Task {
            try? await refreshPort(using: client)
        }
    }

    func receive(_ event: GLKVMWebSocketEvent) {
        guard client != nil, case .object(let state) = event.event else { return }

        if event.eventType == "streamer", case .object(let streamer) = state["streamer"],
           case .object(let hdmi) = streamer["hdmi"], case .bool(let signal) = hdmi["signal"] {
            updateSignal(signal)
        } else if event.eventType == "switch" {
            var links: [Bool]?
            if case .object(let video) = state["video"], case .array(let values) = video["links"] {
                let flags = values.compactMap { value -> Bool? in
                    if case .bool(let flag) = value { return flag }
                    return nil
                }
                if flags.count == values.count { links = flags }
            }
            if case .object(let summary) = state["summary"], case .int(let port) = summary["active_port"],
               port >= 0 {
                eventRevision += 1
                apply(port: port, links: links)
            } else if let links {
                if let activePort {
                    apply(port: activePort, links: links)
                } else {
                    videoLinks = links
                }
            }
        }
    }

    private func apply(port: Int, links: [Bool]?) {
        guard port >= 0, port < Int.max else { return }
        let changed = activePort != nil && activePort != port
        let previousLink = videoLinks.indices.contains(port) ? videoLinks[port] : nil
        activePort = port
        if let links { videoLinks = links }
        if supportsSwitching && changed { monitorTransition(to: port) }
        if videoLinks.indices.contains(port), changed || videoLinks[port] != previousLink {
            updateSignal(videoLinks[port])
        }
    }

    private func updateSignal(_ present: Bool) {
        guard supportsSwitching, hdmiSignal != present else { return }
        hdmiSignal = present
        signalDebounce?.cancel()
        if present {
            noHDMISignal = false
        } else {
            signalDebounce = Task {
                do {
                    try await Task.sleep(for: .seconds(5))
                } catch {
                    return
                }
                noHDMISignal = true
            }
        }
    }

    private func monitorTransition(to port: Int) {
        transition?.cancel()
        switchingTo = port
        let wasMissingSignal = noHDMISignal
        var sawIdle = !hasVideoActivity()
        transition = Task {
            let clock = ContinuousClock()
            let start = clock.now
            for tick in 1...20 {
                do {
                    try await clock.sleep(until: start.advanced(by: .milliseconds(300 * tick)))
                } catch {
                    return
                }
                let streaming = hasVideoActivity()
                if noHDMISignal != wasMissingSignal || (sawIdle && streaming) { break }
                if !streaming { sawIdle = true }
            }
            switchingTo = nil
        }
    }

    private func refreshPort(using client: GLKVMClient) async throws {
        let revision = eventRevision
        let state = try await client.getSwitchState()
        try Task.checkCancellation()
        guard self.client === client else { return }
        if eventRevision == revision {
            apply(port: state.summary.activePort, links: state.video?.links)
        } else if videoLinks.isEmpty, let activePort {
            apply(port: activePort, links: state.video?.links)
        }
    }

    private func waitForPort(_ port: Int, using client: GLKVMClient) async throws {
        try await refreshPort(using: client)
        // A successful switch request can arrive before the active-port event.
        let deadline = ContinuousClock.now + .seconds(6)
        while activePort != port && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(300))
        }
        if activePort != port { try await refreshPort(using: client) }
    }

    func select(_ port: Int, mediaConfirmed: Bool = false) {
        guard let client, let activePort, ports.contains(port), ports.contains(activePort), port != activePort, !isSwitching else { return }
        isSwitching = true
        switchTask = Task {
            defer {
                if !Task.isCancelled { isSwitching = false }
            }
            do {
                if !mediaConfirmed {
                    let media = try await client.getMsdState()
                    try Task.checkCancellation()
                    guard self.activePort != port else { return }
                    if ["drive", "drive_partition"].contains(where: { key in
                        guard case .object(let drive) = media[key] else { return false }
                        return drive["connected"] == .bool(true)
                    }) {
                        notice = .confirmSwitch(port)
                        return
                    }
                }
                try Task.checkCancellation()
                transition?.cancel()
                switchingTo = port
                try await client.setActiveInput(port)
                try Task.checkCancellation()
                try await waitForPort(port, using: client)
                try Task.checkCancellation()
                if self.activePort != port {
                    reportFailure("The KVM did not select \(displayName(for: port)).", for: port)
                }
            } catch {
                guard !Task.isCancelled else { return }
                reportFailure("Couldn’t switch to \(displayName(for: port)). Check the connection to the KVM and try again.", for: port)
            }
        }
    }

    private func reportFailure(_ message: String, for port: Int) {
        if switchingTo == port { switchingTo = nil }
        notice = .failure(message)
    }
}

struct InputSourceMenu: View {
    static let buttonIdentifier = NSUserInterfaceItemIdentifier("InputSourceMenu")

    @ObservedObject var switcher: InputSourceSwitcher

    var body: some View {
        if switcher.supportsSwitching, let port = switcher.activePort {
            PortPopUpButton(switcher: switcher, port: port)
                .id(switcher.ports.count)
                .fixedSize()
        }
    }
}

private struct PortPopUpButton: NSViewRepresentable {
    @ObservedObject var switcher: InputSourceSwitcher
    let port: Int

    @MainActor final class Coordinator: NSObject, NSMenuDelegate {
        let switcher: InputSourceSwitcher

        init(_ switcher: InputSourceSwitcher) { self.switcher = switcher }

        func menuWillOpen(_ menu: NSMenu) { switcher.isMenuOpen = true }
        func menuDidClose(_ menu: NSMenu) { switcher.isMenuOpen = false }

        @objc func selectPort(_ sender: NSMenuItem) {
            switcher.select(sender.tag)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(switcher) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.identifier = InputSourceMenu.buttonIdentifier
        button.bezelStyle = .toolbar
        button.addItem(withTitle: "")
        button.setAccessibilityLabel("Input Source")
        (button.cell as? NSPopUpButtonCell)?.altersStateOfSelectedItem = false
        button.menu?.delegate = context.coordinator
        button.menu?.autoenablesItems = false
        for port in switcher.ports {
            let item = NSMenuItem(title: switcher.displayName(for: port), action: #selector(Coordinator.selectPort(_:)), keyEquivalent: "")
            item.target = context.coordinator
            item.tag = port
            button.menu?.addItem(item)
        }
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        for item in button.itemArray.dropFirst() {
            let input = item.tag
            item.title = switcher.displayName(for: input)
            item.state = input == port ? .on : .off
        }
        button.isEnabled = !switcher.isSwitching
        let name = switcher.displayName(for: port)
        if let label = button.item(at: 0), label.title != name {
            label.title = name
            button.synchronizeTitleAndSelectedItem()
            button.invalidateIntrinsicContentSize()
        }
        button.toolTip = "Input Source (\(name))"
        button.setAccessibilityValue(name)
    }
}

struct InputSourceAlerts: ViewModifier {
    @ObservedObject var switcher: InputSourceSwitcher

    func body(content: Content) -> some View {
        content.alert(item: $switcher.notice) { notice in
            switch notice {
            case .confirmSwitch(let port):
                return Alert(
                    title: Text("Switch Input Source?"),
                    message: Text("Virtual media is connected. Switching inputs may interrupt access to it on the current computer."),
                    primaryButton: .default(Text("Switch to \(switcher.displayName(for: port))")) {
                        switcher.select(port, mediaConfirmed: true)
                    },
                    secondaryButton: .cancel()
                )
            case .failure(let message):
                return Alert(title: Text("Input Switch Failed"), message: Text(message), dismissButton: .default(Text("OK")))
            }
        }
    }
}

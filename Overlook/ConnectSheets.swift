import SwiftUI

struct ConnectionDevicePicker: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    let devices: [KVMDevice]
    @Binding var selection: KVMDevice?

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .large
        button.alignment = .left
        button.cell?.lineBreakMode = .byTruncatingMiddle
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.setAccessibilityLabel("Device")
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose(_:))
        return button
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: nsView.intrinsicContentSize.height)
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.picker = self
        button.isEnabled = isEnabled
        let matches = button.numberOfItems == devices.count && zip(button.itemArray, devices).allSatisfy { item, device in
            item.representedObject as? String == device.id && item.title == device.displayName
        }
        if !matches {
            let menu = NSMenu()
            for device in devices {
                let item = NSMenuItem(title: device.displayName, action: nil, keyEquivalent: "")
                item.representedObject = device.id
                item.toolTip = device.connectionString
                menu.addItem(item)
            }
            button.menu = menu
        }
        if let index = devices.firstIndex(where: { $0.id == selection?.id }), button.indexOfSelectedItem != index {
            button.selectItem(at: index)
        }
        button.toolTip = selection?.displayName
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator: NSObject {
        var picker: ConnectionDevicePicker
        init(_ picker: ConnectionDevicePicker) { self.picker = picker }
        @objc func choose(_ sender: NSPopUpButton) {
            guard let id = sender.selectedItem?.representedObject as? String,
                  let device = picker.devices.first(where: { $0.id == id }) else { return }
            picker.selection = device
        }
    }
}

struct AutomaticConnectionToggle: View {
    @EnvironmentObject private var manager: KVMDeviceManager
    let device: KVMDevice

    var body: some View {
        Toggle("Connect automatically on launch", isOn: Binding(
            get: { manager.automaticallyConnects(to: device) },
            set: { enabled in
                if enabled { manager.setAutomaticConnection(to: device) }
                else if manager.automaticallyConnects(to: device) { manager.setAutomaticConnection(to: nil) }
            }
        ))
        .toggleStyle(.switch).controlSize(.small)
        .help("Only one device can connect when Overlook opens.")
        .accessibilityHint("Connect to \(device.displayName) when Overlook opens.")
    }
}

struct SheetHeading: View {
    let title: String
    let symbol: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.title2.bold())
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct KVMAddress: Equatable {
    let host: String
    let port: Int

    init?(_ input: String, port portText: String) {
        let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let field = portText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, address.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let defaultPort = Int(field.isEmpty ? "443" : field), (1...65535).contains(defaultPort) else { return nil }
        let url = address.contains("://") ? address : "https://\(address)"
        guard let parts = URLComponents(string: url),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/",
              let host = parts.host, !host.isEmpty else { return nil }
        let authority = url.dropFirst((parts.scheme?.count ?? 0) + 3).prefix { $0 != "/" }
        let suffix = authority.dropFirst(host.count)
        if suffix.isEmpty {
            port = defaultPort
        } else {
            guard suffix.first == ":", let value = Int(suffix.dropFirst()), (1...65535).contains(value) else { return nil }
            port = value
        }
        self.host = host.lowercased()
    }
}

struct ManualConnectSheet: View {
    @Binding var isPresented: Bool
    @Binding var hostPort: String
    @Binding var port: String
    @Binding var password: String
    @State private var connectionName = ""

    let savingOnly: Bool
    let onConnect: (String) -> Void

    @FocusState private var addressFocused: Bool

    private var validPort: Bool {
        let value = port.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || (1...65535).contains(Int(value) ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SheetHeading(title: savingOnly ? "Add Device" : "Connect to a KVM",
                         symbol: savingOnly ? "plus.rectangle.on.rectangle" : "display.2",
                         detail: savingOnly ? "Save a KVM address to your device list." : "Enter the device’s address on your network.")
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Host or IP address").fontWeight(.medium)
                    TextField("kvm.local", text: $hostPort)
                        .accessibilityLabel("Host or IP address").focused($addressFocused)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Port").fontWeight(.medium)
                    TextField("443", text: $port).accessibilityLabel("Port")
                }
                .frame(width: 84)
            }
            if !validPort {
                Text("Enter a port between 1 and 65535.").foregroundStyle(.red)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Connection name (optional)").fontWeight(.medium)
                TextField("e.g. Office PC", text: $connectionName)
                    .accessibilityLabel("Connection name")
            }
            if !savingOnly {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Password").fontWeight(.medium)
                    SecureField("Optional", text: $password).accessibilityLabel("Password")
                        .textContentType(.password)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }.keyboardShortcut(.cancelAction)
                Button(savingOnly ? "Add Device" : "Connect") {
                    onConnect(connectionName)
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!validPort || KVMAddress(hostPort, port: port) == nil)
            }
        }
        .controlSize(.large).textFieldStyle(.roundedBorder)
        .padding(24).frame(width: 456)
        .onAppear { addressFocused = true }
        .onDisappear { password = "" }
    }
}

struct PasswordPromptSheet: View {
    @Binding var password: String
    @Binding var twoFactorCode: String
    @Binding var rememberPassword: Bool

    let needsTwoFactorCode: Bool
    let message: String

    let onCancel: () -> Void
    let onConnect: () -> Void

    private enum Field {
        case password
        case twoFactorCode
    }

    @FocusState private var focusedField: Field?

    private var isIncomplete: Bool {
        password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || (needsTwoFactorCode && twoFactorCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeading(title: "Sign in to the KVM", symbol: "lock.fill", detail: message)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder).controlSize(.large)
                .textContentType(.password)
                .focused($focusedField, equals: .password)
            if needsTwoFactorCode {
                TextField("2FA code", text: $twoFactorCode)
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                    .textContentType(.oneTimeCode)
                    .focused($focusedField, equals: .twoFactorCode)
            }
            Toggle("Remember password in Keychain", isOn: $rememberPassword)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                Button("Connect") {
                    onConnect()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isIncomplete)
            }
        }
        .padding(24).frame(width: 456)
        .onAppear { focusedField = needsTwoFactorCode && !password.isEmpty ? .twoFactorCode : .password }
    }
}

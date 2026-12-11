import SwiftUI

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

struct ManualConnectSheet: View {
    @Binding var isPresented: Bool
    @Binding var hostPort: String
    @Binding var port: String
    @Binding var password: String

    let onConnect: () -> Void

    @FocusState private var addressFocused: Bool

    private var validPort: Bool {
        let value = port.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || (1...65535).contains(Int(value) ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SheetHeading(title: "Connect to a KVM", symbol: "display.2",
                         detail: "Enter the device’s address on your network.")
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
                Text("Password").fontWeight(.medium)
                SecureField("Optional", text: $password).accessibilityLabel("Password")
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }.keyboardShortcut(.cancelAction)
                Button("Connect") {
                    onConnect()
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(hostPort.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !validPort)
            }
        }
        .controlSize(.large).textFieldStyle(.roundedBorder)
        .padding(24).frame(width: 456)
        .onAppear { addressFocused = true }
        .onDisappear { password = "" }
    }
}

struct PasswordPromptSheet: View {
    @Binding var isPresented: Bool
    @Binding var password: String
    @Binding var rememberPassword: Bool

    let message: String

    let onCancel: () -> Void
    let onConnect: () -> Void

    @FocusState private var passwordFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeading(title: "Sign in to the KVM", symbol: "lock.fill", detail: message)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder).controlSize(.large).focused($passwordFocused)
            Toggle("Remember password in Keychain", isOn: $rememberPassword)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)
                Button("Connect") {
                    onConnect()
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24).frame(width: 456)
        .onAppear { passwordFocused = true }
    }
}

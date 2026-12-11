import SwiftUI

struct RenameConnectionButton: View {
    @EnvironmentObject private var manager: KVMDeviceManager
    let device: KVMDevice
    @State private var editing: KVMDevice?

    var body: some View {
        Button("Rename…") { editing = device }
            .buttonStyle(.link)
            .accessibilityLabel("Rename connection")
            .help("Rename \(device.displayName)")
            .sheet(item: $editing) { target in
                ConnectionNameEditor(device: target) { name in
                    manager.renameDevice(target, to: name)
                }
            }
    }
}

private struct ConnectionNameEditor: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var draft: String
    let device: KVMDevice
    let onSave: (String) -> Void

    init(device: KVMDevice, onSave: @escaping (String) -> Void) {
        self.device = device
        self.onSave = onSave
        _draft = State(initialValue: device.customName ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeading(title: "Rename Connection", symbol: "pencil", detail: device.connectionString)
            VStack(alignment: .leading, spacing: 6) {
                Text("Connection name").fontWeight(.medium)
                TextField(device.name, text: $draft)
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                    .focused($focused).accessibilityLabel("Connection name")
                Text("Leave blank to use the automatic name.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 420)
        .onAppear { focused = true }
    }
}

import SwiftUI

/// The title bar and the floating full-screen controls share the same actions and state.
struct ContentControlBar: View {
    enum Layout: String {
        case labeled, compact, icons, menu, minimal

        init(width: CGFloat) {
            // Reserve space for the traffic lights, the device name and live statistics.
            switch width {
            case 1140...: self = .labeled
            case 790...: self = .compact
            case 620...: self = .icons
            case 380...: self = .menu
            default: self = .minimal
            }
        }
    }

    enum Action: CaseIterable {
        case devices, fit, clean, typeClipboard, copyText, viewOnly, audio, media, power, settings

        var title: String {
            switch self {
            case .devices: "Connections"
            case .fit: "Fit"
            case .clean: "Clean View"
            case .typeClipboard: RemoteKeyboardAction.paste.title
            case .copyText: RemoteKeyboardAction.copyScreenText.title
            case .viewOnly: "View Only"
            case .audio: "Audio"
            case .media: "Virtual Media"
            case .power: "Power Controls"
            case .settings: "Settings"
            }
        }

        var symbol: String {
            switch self {
            case .devices: "display.2"
            case .fit: "arrow.up.left.and.arrow.down.right"
            case .clean: "rectangle.dashed"
            case .typeClipboard: "keyboard"
            case .copyText: "text.viewfinder"
            case .viewOnly: "eye"
            case .audio: "speaker.wave.2"
            case .media: "externaldrive"
            case .power: "power"
            case .settings: "gearshape"
            }
        }
    }

    let layout: Layout
    let fullscreen: Bool
    let connected: Bool
    let connecting: Bool
    let reconnecting: Bool
    let devicesOpen: Bool
    let canFit: Bool
    let selectingText: Bool
    let viewOnly: Bool
    let canTypeClipboard: Bool
    let canCopyScreenText: Bool
    let shortcuts: RemoteKeyboardShortcuts
    let microphoneOn: Bool
    let canOpenDeviceTools: Bool
    let perform: (Action) -> Void

    var body: some View {
        Group {
            if layout == .menu || layout == .minimal {
                cluster { compactMenu }
            } else {
                HStack(spacing: 8) {
                    cluster { control(.devices) }
                    cluster {
                        control(.fit)
                        if !fullscreen {
                            divider
                            control(.clean)
                        }
                    }
                    cluster {
                        clipboardMenu
                        divider
                        control(.viewOnly)
                    }
                    cluster { control(.audio); divider; control(.media) }
                    cluster { control(.power) }
                    cluster { control(.settings) }
                }
            }
        }
        .fixedSize()
    }

    private func cluster<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 2, content: content)
            .padding(2)
            .background(.primary.opacity(0.055), in: Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.09)).allowsHitTesting(false))
    }

    private var divider: some View {
        Rectangle().fill(.primary.opacity(0.15)).frame(width: 1, height: 12)
    }

    private var connectionStatus: String {
        if reconnecting { return "Reconnecting" }
        if connecting { return "Connecting" }
        return connected ? "Connected" : "Disconnected"
    }

    private func enabled(_ action: Action) -> Bool {
        switch action {
        case .devices: true
        case .fit: canFit
        case .clean: !fullscreen
        case .audio: connected && !connecting
        case .typeClipboard: canTypeClipboard
        case .copyText: canCopyScreenText
        case .viewOnly: connected
        case .media, .power: canOpenDeviceTools
        case .settings: !connecting
        }
    }

    private func selected(_ action: Action) -> Bool {
        switch action {
        case .devices: devicesOpen
        case .copyText: selectingText
        case .viewOnly: viewOnly
        case .audio: microphoneOn
        default: false
        }
    }

    private func hint(_ action: Action) -> String {
        switch action {
        case .devices: "Connections · \(connectionStatus)"
        case .fit: "Fit window to guest resolution"
        case .clean: "Hide window controls. Press ⌃⌘C to restore them."
        case .typeClipboard, .copyText: action.title
        case .viewOnly: viewOnly ? "Resume keyboard and mouse control (⇧⌘M)" : "Pause keyboard and mouse control (⇧⌘M)"
        case .audio: microphoneOn ? "Audio controls · Microphone on" : "Audio controls · Sound and microphone"
        case .media: viewOnly ? "Switch to Control to use Virtual Media" : "Virtual Media · Share files or mount a disk image"
        case .power: viewOnly ? "Switch to Control to use ATX power" : "Open power and restart controls"
        case .settings: "Settings (⌘,)"
        }
    }

    private func control(_ action: Action) -> some View {
        let active = selected(action)
        let labeled = layout == .labeled && action != .power && action != .settings
            || layout == .compact && (action == .devices || action == .viewOnly)
        return Button {
            perform(action)
        } label: {
            HStack(spacing: 5) {
                if action == .devices && labeled && (connected || connecting || reconnecting) {
                    Circle().fill(connecting || reconnecting ? Color.orange : .green)
                        .frame(width: 7, height: 7)
                } else {
                    Image(systemName: action == .audio && microphoneOn ? "mic.fill" : action == .viewOnly && active ? "eye.fill" : action.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 16)
                }
                if labeled {
                    Text(action.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    if action == .devices {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                }
            }
            .padding(.horizontal, labeled ? 9 : 6)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(ControlStyle(active: active, power: action == .power))
        .disabled(!enabled(action))
        .help(hint(action))
        .accessibilityLabel(action == .devices ? "\(action.title), \(connectionStatus)" : action.title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private var clipboardCommands: some View {
        clipboardCommand(.typeClipboard, shortcut: shortcuts[.paste])
        clipboardCommand(.copyText, shortcut: shortcuts[.copyScreenText])
    }

    private func clipboardCommand(_ action: Action, shortcut: RemoteKeyboardShortcut?) -> some View {
        let title = action == .copyText && selectingText ? "Cancel Text Selection" : action.title
        let label = shortcut.map { title + "   " + $0.displayString } ?? title
        return Button { perform(action) } label: { Label(label, systemImage: action.symbol) }
            .disabled(!enabled(action))
    }

    private var clipboardMenu: some View {
        Menu { clipboardCommands } label: {
            HStack(spacing: 5) {
                Image(systemName: "clipboard").frame(width: 16)
                if layout == .labeled {
                    Text("Clipboard").font(.system(size: 12, weight: .medium))
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
            }
            .padding(.horizontal, layout == .labeled ? 9 : 6)
            .frame(height: 24)
            .foregroundStyle(selectingText ? Color.accentColor : .primary)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(!canTypeClipboard && !canCopyScreenText)
        .help("Type Mac clipboard text or copy text from the remote screen")
        .accessibilityLabel("Clipboard")
    }

    // At very small window sizes keep every command reachable without clipping the title bar.
    private var compactMenu: some View {
        Menu {
            ForEach(Action.allCases, id: \.self) { action in
                if action == .typeClipboard {
                    Divider()
                    Menu { clipboardCommands } label: { Label("Clipboard", systemImage: "clipboard") }
                        .disabled(!canTypeClipboard && !canCopyScreenText)
                } else if action != .copyText && (action != .clean || !fullscreen) {
                    if action == .fit || action == .media || action == .power { Divider() }
                    Button {
                        perform(action)
                    } label: {
                        Label(action.title, systemImage: selected(action) ? "checkmark" : action.symbol)
                    }
                    .disabled(!enabled(action))
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "ellipsis.circle").font(.system(size: 14, weight: .medium))
                if layout == .menu {
                    Text("Controls").font(.system(size: 12, weight: .medium))
                }
            }
            .padding(.horizontal, layout == .menu ? 9 : 6)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(minWidth: layout == .menu ? 88 : 28, minHeight: 24)
        .help("Viewer controls")
        .accessibilityLabel("Viewer controls")
    }

    private struct ControlStyle: ButtonStyle {
        let active: Bool
        let power: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hovered = false

        func makeBody(configuration: Configuration) -> some View {
            let highlight = hovered && enabled
            let tint = power && highlight ? Color.red : Color.primary
            configuration.label
                .foregroundStyle(active ? Color.white : tint)
                .background {
                    Capsule().fill(active ? Color.accentColor : tint.opacity(highlight ? 0.1 : 0))
                    if configuration.isPressed { Capsule().fill(.black.opacity(0.15)) }
                }
                .opacity(enabled ? 1 : 0.38)
                .onHover { hovered = $0 }
        }
    }
}

struct QuickAudioPanel: View {
    @ObservedObject var manager: WebRTCManager
    let device: KVMDevice
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Audio", systemImage: "speaker.wave.2.fill").font(.title2.bold())
            ConnectionAudioToggle(title: "Play remote sound", manager: manager, device: device, microphone: false)
            PlaybackVolumeControl(manager: manager, device: device)
            Divider()
            ConnectionAudioToggle(title: "Share Mac microphone", manager: manager, device: device, microphone: true)
            Text("These settings are remembered for \(device.displayName).")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let notice = manager.audioNotice {
                Text(notice).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if manager.updatingAudio { ProgressView().controlSize(.small) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .toggleStyle(.switch).padding(24).frame(width: 350)
    }

}

struct ConnectionAudioToggle: View {
    let title: String
    @ObservedObject var manager: WebRTCManager
    let device: KVMDevice?
    let microphone: Bool

    var body: some View {
        Toggle(title, isOn: Binding(get: {
            let preferences = manager.audioPreferences(for: device)
            return microphone ? preferences.microphone : preferences.playback
        }, set: { enabled in Task { await manager.setAudio(microphone: microphone, enabled: enabled, for: device) } }))
        .disabled(manager.updatingAudio || manager.isConnecting)
    }
}

struct PlaybackVolumeControl: View {
    @ObservedObject var manager: WebRTCManager
    let device: KVMDevice?

    var body: some View {
        let preferences = manager.audioPreferences(for: device)
        HStack {
            Image(systemName: "speaker.fill").accessibilityHidden(true)
            Slider(value: Binding(get: { manager.audioPreferences(for: device).volume }, set: { manager.setPlaybackVolume($0, for: device) }),
                   in: 0...1)
                .accessibilityLabel("Remote playback volume")
            Text(preferences.volume.formatted(.percent)).monospacedDigit().frame(minWidth: 42, alignment: .trailing)
        }
        .disabled(!preferences.playback)
    }
}

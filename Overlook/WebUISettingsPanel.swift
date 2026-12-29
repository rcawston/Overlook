import SwiftUI
import AppKit

enum SettingsPage: String, CaseIterable, Identifiable {
    case connections = "Connections"
    case keyboard = "Keyboard"
    case shortcuts = "Shortcuts"
    case mouse = "Mouse"
    case video = "Video"
    case audio = "Audio"
    case appearance = "Appearance"
    case hardware = "KVM Hardware"
    case updates = "Updates"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .connections: "display.2"
        case .keyboard: "keyboard"
        case .shortcuts: "command"
        case .mouse: "computermouse.fill"
        case .video: "video.fill"
        case .audio: "speaker.wave.2.fill"
        case .appearance: "circle.lefthalf.filled"
        case .hardware: "cpu"
        case .updates: "arrow.down.circle"
        }
    }

    var color: Color {
        switch self {
        case .connections: .teal
        case .keyboard: .blue
        case .shortcuts: .indigo
        case .mouse: .orange
        case .video: .green
        case .audio: .pink
        case .appearance: .purple
        case .hardware: .gray
        case .updates: .blue
        }
    }

    private var keywords: String {
        switch self {
        case .connections: "device devices network saved add scan rename name address host port password forget startup automatically launch connect disconnect"
        case .keyboard: "capture exclusive control release escape accessibility paste layout keymap input frame border outline color colour opacity transparency"
        case .shortcuts: "copy clipboard paste record hotkey command insert delete keyboard actions"
        case .mouse: "control pointer mode absolute relative polling sensitivity scroll rate direction jiggle"
        case .video: "screen display quality latency fps bitrate frame rate gop resolution orientation cursor edid hdmi streamer delay"
        case .audio: "sound speaker microphone mic input output playback reconnect"
        case .appearance: "theme light dark system color mode"
        case .hardware: "device fingerbot strength reset restart hid troubleshooting maintenance errors history"
        case .updates: "check software version release automatic background download install"
        }
    }

    static func matching(_ query: String) -> [Self] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        return allCases.filter { page in
            let index = page.rawValue + " " + page.keywords
            return terms.allSatisfy { index.localizedCaseInsensitiveContains($0) }
        }
    }
}

struct WebUISettingsPanel: View {
    @EnvironmentObject var updates: AppUpdates
    @EnvironmentObject var webRTCManager: WebRTCManager
    @EnvironmentObject var inputManager: InputManager
    @EnvironmentObject var kvmDeviceManager: KVMDeviceManager

    @Binding var isPresented: Bool
    @Binding var page: SettingsPage
    let settingsDevice: KVMDevice?
    @State private var recordingShortcut: RemoteKeyboardAction?
    let onOpenConnections: () -> Void

    @AppStorage("overlook.appAppearance") private var appAppearance: String = "system"

    @AppStorage("overlook.audio.inputDeviceUID") private var audioInputDeviceUID: String = ""
    @AppStorage("overlook.audio.outputDeviceUID") private var audioOutputDeviceUID: String = ""

    @State private var config: GLKVMSystemConfig?
    /// The settings as the device last reported them. A save sends only what differs from these.
    @State private var deviceConfig: GLKVMSystemConfig?
    @State private var keymaps: GLKVMHidKeymapsState?
    @State private var streamerState: GLKVMStreamerState?
    @State private var isLoading = false
    @State private var isApplying = false
    @State private var isApplyingStreamer = false
    @State private var errorMessage: String?

    private struct ErrorEntry: Identifiable, Hashable {
        let id = UUID()
        let date: Date
        let message: String
    }

    @State private var errorHistory: [ErrorEntry] = []
    @State private var showingErrorHistory: Bool = false

    @State private var search = ""
    @State private var profileEditor: DisplayProfileEditor?
    @State private var confirmReset = false
    @State private var isResetting = false
    @State private var customResolution = false
    @State private var initialResolution = ""

    @State private var currentEdid: String = ""

    @State private var selectedVideoQualityPreset: Int = 1

    @State private var applyTask: Task<Void, Never>?
    @State private var applyStreamerTask: Task<Void, Never>?

    @State private var streamerDesiredFps: Int = 30
    @State private var streamerQuality: Int = 80
    @State private var streamerH264Bitrate: Int = 2000
    @State private var streamerH264Gop: Int = 30
    @State private var streamerZeroDelay: Bool = false
    @State private var streamerResolution: String = ""

    @State private var audioInputDevices: [CoreAudioDeviceInfo] = []
    @State private var audioOutputDevices: [CoreAudioDeviceInfo] = []

    @State private var streamerDesiredFpsText: String = ""
    @State private var streamerQualityText: String = ""
    @State private var streamerH264BitrateText: String = ""
    @State private var streamerH264GopText: String = ""

    private var streamerFeatures: GLKVMStreamerState.Features? { streamerState?.features }
    private var streamerLimits: GLKVMStreamerState.Limits? { streamerState?.limits }

    private enum StreamerField: Hashable {
        case fps
        case quality
        case bitrate
        case gop
        case resolution
    }

    @FocusState private var focusedStreamerField: StreamerField?

    private let processingOptions: [(String, String)] = [
        ("low_latency_first", "Low latency"),
        ("quality_first", "Smart"),
    ]

    private let videoQualityCustomTag: Int = -1
    private let videoQualityInsaneTag: Int = 4

    private let appAppearanceOptions: [(String, String)] = [
        ("system", "System"),
        ("light", "Light"),
        ("dark", "Dark"),
    ]

    private let integerFormatter: NumberFormatter = {
        let nf = NumberFormatter()
        nf.numberStyle = .none
        nf.generatesDecimalNumbers = false
        return nf
    }()

    private let reverseScrollingOptions: [(String, String)] = [
        ("STANDARD", "Standard"),
        ("VERTICAL", "Vertical"),
        ("HORIZONTAL", "Horizontal"),
        ("BOTH", "Both"),
    ]

    private let themeOptions: [(String, String)] = [
        ("0", "Light"),
        ("1", "Dark"),
    ]

    private var matchingPages: [SettingsPage] {
        SettingsPage.matching(search).filter { $0 != .updates || updates.isAvailable }
    }
    private var currentPage: SettingsPage? {
        matchingPages.contains(page) ? page : matchingPages.first
    }
    private var connected: Bool {
        kvmDeviceManager.connectedDevice != nil && kvmDeviceManager.glkvmClient != nil
    }
    private var busy: Bool { isLoading || isApplying || isApplyingStreamer || isResetting }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Divider()
                VStack(spacing: 0) {
                    if let currentPage {
                        HStack {
                            Text(currentPage.rawValue).font(.title2.bold())
                            Spacer()
                            if busy {
                                ProgressView().controlSize(.small)
                                Text(isLoading ? "Loading…" : "Applying…")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 22)
                        .padding(.top, 20)
                        .padding(.bottom, 4)
                        Form {
                            switch currentPage {
                            case .connections:
                                Section {
                                    Text("Add or rename a KVM, manage saved passwords, or choose which connection opens on launch.")
                                    Button("Open Connections", action: onOpenConnections)
                                }
                            case .keyboard: keyboardPage
                            case .shortcuts: shortcutsPage
                            case .mouse: remoteControls { mousePage }
                            case .video: remoteControls { videoPage }
                            case .audio: audioPage
                            case .appearance: appearancePage
                            case .hardware: hardwarePage
                            case .updates: updatesPage
                            }
                        }
                        .formStyle(.grouped)
                        .scrollContentBackground(.hidden)
                        .toggleStyle(.switch)
                        .id(currentPage)
                    } else {
                        ContentUnavailableView.search(text: search)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if let errorMessage { errorBanner(errorMessage) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
            }
            Divider()
            HStack(spacing: 8) {
                Image(systemName: connected ? "checkmark.circle.fill" : "circle.dotted")
                    .foregroundStyle(connected ? Color.green : Color.secondary)
                Text(connected ? kvmDeviceManager.connectedDevice?.displayName ?? "Connected" : "No device connected")
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Done") { isPresented = false }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 756, height: 532)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: $profileEditor) { editor in
            DisplayProfileChooser(editor: editor)
        }
        .sheet(isPresented: $showingErrorHistory) {
            ErrorHistorySheet(entries: errorHistory)
        }
        .alert("Reset input and video?", isPresented: $confirmReset) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) { Task { await resetKVM() } }
        } message: {
            Text("The KVM will restart its input and video services. Control and picture may briefly stop. The remote computer will stay on.")
        }
        .task(id: kvmDeviceManager.glkvmClient.map(ObjectIdentifier.init)) {
            await load()
        }
    }

    @ViewBuilder private var updatesPage: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                    Text("Overlook \(version)").fontWeight(.medium)
                    if updates.updateAvailable {
                        Text("A new version is available.").foregroundStyle(.secondary)
                    } else if let date = updates.lastCheck {
                        Text("Last checked \(date.formatted(date: .abbreviated, time: .shortened))")
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                UpdateCheckButton(updates: updates, input: inputManager)
            }
        }
        Section {
            Toggle("Check for updates automatically", isOn: Binding(
                get: { updates.checksAutomatically },
                set: { updates.setAutomaticChecks($0) }
            ))
        } footer: {
            Text("Background checks use GitHub Releases. A new version appears in the Overlook menu without interrupting your session. You choose when to install and restart.")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Settings").font(.title2.bold()).padding(.top, 20).padding(.leading, 18)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search settings", text: $search)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Search settings")
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 14)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(matchingPages) { item in
                        Button {
                            if item == .connections {
                                onOpenConnections()
                            } else {
                                page = item
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: item.symbol)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white)
                                    .frame(width: 24, height: 24)
                                    .background(item.color.gradient, in: RoundedRectangle(cornerRadius: 6))
                                Text(item.rawValue)
                                    .fontWeight(item == currentPage ? .semibold : .regular)
                                Spacer()
                                if item == .connections {
                                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                                        .accessibilityHidden(true)
                                }
                            }
                            .padding(8)
                            .background(item == currentPage ? Color.accentColor.opacity(0.18) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(item == currentPage ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 10)
            }
        }
        .frame(width: 202)
        .background(.regularMaterial)
    }

    @ViewBuilder
    private func remoteControls<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if connected && config != nil {
            content().disabled(isLoading || isApplying || isResetting)
        } else if !isLoading {
            Section {
                Label(connected ? "Device settings unavailable" : "Connect to a KVM to use these settings.",
                      systemImage: connected ? "exclamationmark.triangle" : "display.2")
                    .foregroundStyle(.secondary)
                if connected {
                    Button("Try Again") { Task { await load() } }
                } else {
                    Button("Open Connections", action: onOpenConnections)
                }
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(message).lineLimit(3).textSelection(.enabled).help(message)
                HStack(spacing: 14) {
                    Button("Show History…") { showingErrorHistory = true }
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(message, forType: .string)
                    }
                }
                .buttonStyle(.link)
            }
            Spacer()
            Button { self.errorMessage = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).accessibilityLabel("Dismiss error")
        }
        .padding(14).background(.orange.opacity(0.1))
    }

    @ViewBuilder private var keyboardPage: some View {
        Section("Control from this Mac") {
            Toggle("Exclusive keyboard capture", isOn: $inputManager.usesExclusiveKeyboard)
            if inputManager.usesExclusiveKeyboard {
                Picker("Return to this Mac", selection: $inputManager.releaseKey) {
                    ForEach(KeyboardRelease.allCases) { key in Text(key.keyNames).tag(key) }
                }
                CaptureFrameColorControl()
                Text("Click the video to send shortcuts to the remote computer. Press \(inputManager.releaseKey.keyNames) to return control to this Mac.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Standard control keeps macOS shortcuts on this Mac. Choose which commands to send in Shortcuts.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        remoteControls {
            Section("Remote keyboard") {
                Toggle("Keyboard control", isOn: bindingBool(
                    get: { $0.keyboardControl }, set: { $0.keyboardControl = $1 }, defaultValue: true
                ))
                Picker("KVM keymap", selection: bindingString(
                    get: { $0.keymap }, set: { $0.keymap = $1 }, defaultValue: "en-us"
                )) {
                    ForEach(availableKeymaps(), id: \.self) { Text($0).tag($0) }
                }
                if let device = kvmDeviceManager.connectedDevice {
                    Picker("Paste layout", selection: Binding(
                        get: { device.pasteKeymap ?? "" },
                        set: { kvmDeviceManager.setPasteKeymap($0.isEmpty ? nil : $0, for: device) }
                    )) {
                        Text(automaticPasteKeymapLabel()).tag("")
                        ForEach(availablePasteKeymaps(current: device.pasteKeymap), id: \.self) { Text($0).tag($0) }
                    }
                    Text("If pasted characters look wrong, match the paste layout to the remote computer’s keyboard. This choice is saved per device.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private var shortcutsPage: some View {
        Section("Clipboard") {
            if let device = settingsDevice {
                LabeledContent("Connection", value: device.displayName)
                ForEach([RemoteKeyboardAction.paste, .copyScreenText]) { action in
                    RemoteKeyboardShortcutRow(action: action, isActive: isPresented, connection: device.connectionString,
                                              recordingAction: $recordingShortcut)
                }
                .id(device.connectionString.lowercased())
                Text("Use the remote computer’s usual keys to copy and paste there. These shortcuts transfer text between machines. Clear a shortcut to use its Clipboard menu action only.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Select a connection to customize its clipboard shortcuts.")
                    .foregroundStyle(.secondary)
            }
        }
        if inputManager.usesExclusiveKeyboard {
            Section("During exclusive capture") {
                shortcut("Return to this Mac", inputManager.releaseKey.keyNames)
                Button("Keyboard Settings") { search = ""; page = .keyboard }
            }
        } else {
            Section("Standard control · All connections") {
                ForEach([RemoteKeyboardAction.insert, .ctrlAltDelete]) { action in
                    RemoteKeyboardShortcutRow(action: action, isActive: isPresented, connection: settingsDevice?.connectionString,
                                              recordingAction: $recordingShortcut)
                }
            }
        }
        if let shortcuts = config?.shortcuts, !shortcuts.isEmpty {
            Section("KVM shortcuts") {
                ForEach(shortcuts, id: \.self) { shortcut($0.label, $0.keys.joined(separator: " + ")) }
            }
        }
    }

    private func shortcut(_ title: String, _ keys: String) -> some View {
        LabeledContent(title) {
            Text(keys).font(.system(.body, design: .rounded).weight(.medium))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
        }
    }

    @ViewBuilder private var mousePage: some View {
        Section("Pointer") {
            Toggle("Mouse control", isOn: bindingBool(
                get: { $0.mouseControl }, set: { $0.mouseControl = $1 }, defaultValue: true
            ))
            Picker("Tracking mode", selection: bindingBool(
                get: { $0.isAbsoluteMouse }, set: { $0.isAbsoluteMouse = $1 }, defaultValue: true
            )) {
                Text("Absolute").tag(true)
                Text("Relative").tag(false)
            }
            Text("Absolute matches the pointer to its position in the video. Relative sends movement and uses the sensitivity below.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            integerSetting("Sensitivity", \.relativeSense, 10, 1...60)
            integerSetting("Polling rate", \.mousePolling, 10, 1...60)
            Toggle("Jiggle mouse", isOn: bindingBool(
                get: { $0.mouseJiggle }, set: { $0.mouseJiggle = $1 }, defaultValue: false
            ))
        }
        Section("Scrolling") {
            Picker("Reverse scrolling", selection: bindingString(
                get: { $0.reverseScrolling }, set: { $0.reverseScrolling = $1 }, defaultValue: "STANDARD"
            )) {
                ForEach(reverseScrollingOptions, id: \.0) { value, label in
                    Text(value == "STANDARD" ? "Off" : label).tag(value)
                }
            }
            integerSetting("Scroll rate", \.scrollRate, 5, 1...30)
        }
    }

    private func integerSetting(_ title: String, _ path: WritableKeyPath<GLKVMSystemConfig, Int>,
                            _ fallback: Int, _ range: ClosedRange<Int>) -> some View {
        let value = bindingInt(get: { $0[keyPath: path] },
                               set: { $0[keyPath: path] = min(range.upperBound, max(range.lowerBound, $1)) },
                               defaultValue: fallback)
        return LabeledContent(title) {
            TextField(title, value: value, formatter: integerFormatter)
                .labelsHidden().textFieldStyle(.roundedBorder)
                .frame(width: 64).multilineTextAlignment(.trailing)
            Stepper(title, value: value, in: range).labelsHidden()
        }
    }

    @ViewBuilder private var videoPage: some View {
        Section("Streaming") {
            Picker("Processing", selection: bindingString(
                get: { $0.videoProcessing },
                set: { $0.videoProcessing = $1; webRTCManager.setPreferLowLatencyPlayout($1 == "low_latency_first") },
                defaultValue: "low_latency_first"
            )) {
                if let mode = config?.videoProcessing, !processingOptions.contains(where: { $0.0 == mode }) {
                    Text("Device default").tag(mode)
                }
                ForEach(processingOptions, id: \.0) { value, label in Text(label).tag(value) }
            }
            Picker("Quality", selection: Binding(
                get: { selectedVideoQualityPreset },
                set: { value in
                    guard value != selectedVideoQualityPreset else { return }
                    selectedVideoQualityPreset = value
                    Task { await applyVideoQualityPreset(value) }
                }
            )) {
                Text("Low · 0.5 Mbps").tag(0)
                Text("Medium · 2 Mbps").tag(1)
                Text("High · 5 Mbps").tag(2)
                Text("Ultra · 8 Mbps").tag(3)
                Text("Maximum · 20 Mbps").tag(videoQualityInsaneTag)
                Text("Custom").tag(videoQualityCustomTag)
            }
            .disabled(busy)
            Text("Low latency favors a fast response. Higher quality uses more bandwidth. Choose Custom to adjust frame rate and encoding.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if selectedVideoQualityPreset == videoQualityCustomTag { customStream }
        Section("Display") {
            Picker("Orientation", selection: bindingInt(
                get: { $0.orientation }, set: { $0.orientation = $1 }, defaultValue: 0
            )) {
                ForEach([0, 90, 180, 270], id: \.self) { Text("\($0)°").tag($0) }
            }
            Toggle("Show cursor", isOn: bindingBool(
                get: { $0.showCursor }, set: { $0.showCursor = $1 }, defaultValue: true
            ))
            HStack(spacing: 12) {
                Image(systemName: "display").font(.title3).foregroundStyle(Color.accentColor)
                    .frame(width: 32, height: 32)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Display profile (EDID)").fontWeight(.medium)
                    Text(DisplayProfile.summary(for: currentEdid)).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Choose Profile…", action: openDisplayProfiles)
                    .help("Choose the display that the remote computer detects")
            }
            .disabled(busy)
        }
    }

    private var customStream: some View {
        Section("Custom encoding") {
            streamNumber("Frame rate (fps)", .fps, $streamerDesiredFpsText, $streamerDesiredFps,
                         (streamerLimits?.desiredFps.min ?? 1)...(streamerLimits?.desiredFps.max ?? 60))
            streamNumber("Quality", .quality, $streamerQualityText, $streamerQuality, 0...100)
                .disabled(streamerFeatures?.quality == false)
            streamNumber("Bitrate (kbps)", .bitrate, $streamerH264BitrateText, $streamerH264Bitrate,
                         (streamerLimits?.h264Bitrate.min ?? 100)...(streamerLimits?.h264Bitrate.max ?? 20000))
                .disabled(streamerFeatures?.h264 == false)
            streamNumber("Keyframe interval (GOP)", .gop, $streamerH264GopText, $streamerH264Gop,
                         (streamerLimits?.h264Gop.min ?? 1)...(streamerLimits?.h264Gop.max ?? 300))
                .disabled(streamerFeatures?.h264 == false)
            Toggle("Zero delay", isOn: Binding(get: { streamerZeroDelay }, set: {
                streamerZeroDelay = $0
                scheduleStreamerApply()
            }))
            .disabled(streamerFeatures?.zeroDelay == false)
            Picker("Resolution", selection: streamerResolutionSelection) {
                Text("Automatic").tag("")
                ForEach(["1920x1080", "1600x900", "1280x720", "1024x768"], id: \.self) { Text($0).tag($0) }
                Text("Custom").tag("custom")
            }
            .disabled(streamerFeatures?.resolution == false)
            if streamerResolutionSelection.wrappedValue == "custom" {
                TextField("Custom resolution", text: $streamerResolution, prompt: Text("1920x1080"))
                    .textFieldStyle(.roundedBorder).focused($focusedStreamerField, equals: .resolution)
                    .disabled(streamerFeatures?.resolution == false)
                    .onSubmit { focusedStreamerField = nil }
            }
        }
        .disabled(streamerState == nil)
        .onChange(of: focusedStreamerField) { old, new in
            if old != nil, old != new { commitStreamerEditsAndApplyIfNeeded() }
        }
        .onDisappear {
            if focusedStreamerField != nil { commitStreamerEditsAndApplyIfNeeded() }
        }
    }

    private func streamNumber(_ title: String, _ field: StreamerField, _ draft: Binding<String>,
                              _ number: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        LabeledContent(title) {
            TextField(title, text: draft).labelsHidden()
                .frame(width: 82).textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .focused($focusedStreamerField, equals: field)
                .onSubmit { focusedStreamerField = nil }
            Stepper(title, value: Binding(get: { number.wrappedValue }, set: {
                number.wrappedValue = $0
                draft.wrappedValue = String($0)
                scheduleStreamerApply()
            }), in: range).labelsHidden().disabled(focusedStreamerField == field)
        }
    }

    @ViewBuilder private var audioPage: some View {
        Section("Listen on this Mac") {
            ConnectionAudioToggle(title: "Play remote audio", manager: webRTCManager, device: settingsDevice, microphone: false)
            PlaybackVolumeControl(manager: webRTCManager, device: settingsDevice)
            audioPicker("Output", $audioOutputDeviceUID, audioOutputDevices)
        }
        Section("Send to the remote computer") {
            if let notice = webRTCManager.audioNotice { Text(notice).foregroundStyle(.secondary) }
            ConnectionAudioToggle(title: "Share microphone", manager: webRTCManager, device: settingsDevice, microphone: true)
            audioPicker("Microphone", $audioInputDeviceUID, audioInputDevices)
        }
        Section {
            if let settingsDevice {
                Text("Sound, volume and microphone sharing are remembered for \(settingsDevice.displayName).")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("These choices apply to the next KVM you select or connect to during this session.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if connected {
                Text("Reconnect after choosing a different input or output device.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Refresh Devices") { refreshAudioDevices() }
                Spacer()
                if connected {
                    Button("Reconnect Stream") { Task { await reconnectWebRTC() } }
                        .disabled(webRTCManager.isConnecting)
                }
            }
        }
        .onAppear { refreshAudioDevices() }
    }

    private func audioPicker(_ title: String, _ selection: Binding<String>, _ devices: [CoreAudioDeviceInfo]) -> some View {
        Picker(title, selection: selection) {
            Text("System Default").tag("")
            if !selection.wrappedValue.isEmpty && !devices.contains(where: { $0.uid == selection.wrappedValue }) {
                Text("Unavailable").tag(selection.wrappedValue)
            }
            ForEach(devices, id: \.uid) { Text($0.name).tag($0.uid) }
        }
    }

    @ViewBuilder private var appearancePage: some View {
        Section("Overlook on this Mac") {
            Picker("Appearance", selection: $appAppearance) {
                ForEach(appAppearanceOptions, id: \.0) { value, label in Text(label).tag(value) }
            }
            .pickerStyle(.segmented)
        }
        remoteControls {
            Section("KVM web interface") {
                Picker("Color mode", selection: bindingString(
                    get: { $0.themeMode }, set: { $0.themeMode = $1 }, defaultValue: "0"
                )) {
                    if let mode = config?.themeMode, !themeOptions.contains(where: { $0.0 == mode }) {
                        Text(mode == "auto" ? "Automatic" : "Device default").tag(mode)
                    }
                    ForEach(themeOptions, id: \.0) { value, label in Text(label).tag(value) }
                }
            }
        }
    }

    @ViewBuilder private var hardwarePage: some View {
        if let device = kvmDeviceManager.connectedDevice {
            Section("Connected KVM") {
                LabeledContent("Name", value: device.displayName).textSelection(.enabled)
                LabeledContent("Address", value: device.connectionString).textSelection(.enabled)
            }
        }
        remoteControls {
            Section("Accessories") {
                integerSetting("Fingerbot strength", \.fingerbotStrength, 0, 0...100)
            }
            Section("Troubleshooting") {
                Text("Restart the KVM’s keyboard, mouse and video services if input or video stops responding.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Reset Input and Video…") { confirmReset = true }.disabled(busy)
            }
        }
        if !errorHistory.isEmpty {
            Section { Button("Show Error History…") { showingErrorHistory = true } }
        }
    }

    private func applyVideoQualityPreset(_ preset: Int) async {
        guard preset != videoQualityCustomTag else { return }
        guard let client = kvmDeviceManager.glkvmClient else { return }

        var params: [String: String] = [:]
        var streamQuality: Int? = nil

        switch preset {
        case 0:
            params = ["h264_bitrate": "500", "h264_gop": "30"]
            streamQuality = 0
        case 1:
            params = ["h264_bitrate": "2000", "h264_gop": "30"]
            streamQuality = 1
        case 2:
            params = ["h264_bitrate": "5000", "h264_gop": "60"]
            streamQuality = 2
        case 3:
            params = ["h264_bitrate": "8000", "h264_gop": "60"]
            streamQuality = 3
        case videoQualityInsaneTag:
            params = ["quality": "100", "h264_bitrate": "20000", "h264_gop": "60"]
            streamQuality = 3
        default:
            return
        }

        await MainActor.run {
            isApplyingStreamer = true
        }

        do {
            try await client.setStreamerParams(params)
            try? await Task.sleep(nanoseconds: 300_000_000)
            let st = try? await client.getStreamerState()
            await MainActor.run {
                streamerState = st
                syncStreamerDraft(from: st)
            }
        } catch {
            await MainActor.run {
                recordError("Failed to apply quality preset: \(error)")
            }
        }

        await MainActor.run {
            isApplyingStreamer = false
            if let streamQuality {
                updateConfig { $0.streamQuality = streamQuality }
            }
        }
    }

    private struct ErrorHistorySheet: View {
        @Environment(\.dismiss) private var dismiss
        let entries: [ErrorEntry]

        private static let dateFormatter: DateFormatter = {
            let df = DateFormatter()
            df.dateStyle = .short
            df.timeStyle = .medium
            return df
        }()

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Error History")
                        .font(.headline)
                    Spacer()
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(entries) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(Self.dateFormatter.string(from: entry.date))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text(entry.message)
                                    .font(.caption)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Divider()
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                }

                HStack {
                    Button("Copy Latest") {
                        if let latest = entries.first?.message {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(latest, forType: .string)
                        }
                    }
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal)
                .padding(.bottom, 10)
            }
            .padding(18).frame(width: 520, height: 360)
        }
    }

    @MainActor
    private func recordError(_ message: String) {
        errorMessage = message
        errorHistory.insert(ErrorEntry(date: Date(), message: message), at: 0)
        if errorHistory.count > 50 {
            errorHistory.removeLast(errorHistory.count - 50)
        }
    }

    private func availableKeymaps() -> [String] {
        if let keymaps {
            let list = keymaps.keymaps.available
            if let current = config?.keymap, !current.isEmpty, !list.contains(current) {
                return [current] + list
            }
            return list
        }
        if let current = config?.keymap, !current.isEmpty {
            return [current]
        }
        return ["en-us"]
    }

    /// Common kvmd keymap names, used when the device does not report its own list.
    private static let fallbackPasteKeymaps: [String] = [
        "en-us", "en-gb", "de", "de-ch", "fr", "fr-be", "fr-ch", "es", "it",
        "nl", "pt", "pt-br", "da", "fi", "no", "sv", "pl", "ja",
    ]

    private func availablePasteKeymaps(current: String?) -> [String] {
        var list = keymaps?.keymaps.available ?? []
        if list.isEmpty {
            list = Self.fallbackPasteKeymaps
        }
        // Keep a saved layout selectable even if the device no longer lists it.
        if let current, !current.isEmpty, !list.contains(current) {
            list.insert(current, at: 0)
        }
        return list
    }

    private func automaticPasteKeymapLabel() -> String {
        if let current = config?.keymap, !current.isEmpty {
            return "Automatic (\(current))"
        }
        return "Automatic"
    }

    @MainActor private func load() async {
        config = nil
        deviceConfig = nil
        isLoading = false
        confirmReset = false
        customResolution = false
        profileEditor = nil
        currentEdid = ""
        guard let client = kvmDeviceManager.glkvmClient else {
            await MainActor.run {
                keymaps = nil
                streamerState = nil
                selectedVideoQualityPreset = 1
            }
            return
        }
        await MainActor.run {
            isLoading = true
        }
        do {
            async let keymaps = client.getHidKeymaps()
            async let streamer = client.getStreamerState()
            let config = try await client.getSystemConfig()
            let km = try await keymaps
            let st = try await streamer
            let edidValue = try await client.getEDID()
            guard !Task.isCancelled, client === kvmDeviceManager.glkvmClient else { return }
            await MainActor.run {
                self.config = config
                self.deviceConfig = config
                inputManager.setGLKVMAbsoluteMouseMode(config.isAbsoluteMouse)
                webRTCManager.setPreferLowLatencyPlayout(config.videoProcessing == "low_latency_first")
                self.keymaps = km
                self.streamerState = st
                self.currentEdid = edidValue
                if let params = st.params,
                   params.h264Bitrate == 20000,
                   params.h264Gop == 60,
                   params.quality == 100 {
                    selectedVideoQualityPreset = videoQualityInsaneTag
                } else if (0...3).contains(config.streamQuality) {
                    selectedVideoQualityPreset = config.streamQuality
                } else {
                    selectedVideoQualityPreset = videoQualityCustomTag
                }
                syncStreamerDraft(from: st)
                isLoading = false
            }
        } catch {
            await MainActor.run {
                guard !Task.isCancelled, client === kvmDeviceManager.glkvmClient else { return }
                isLoading = false
                recordError("Failed to load settings: \(error)")
            }
        }
    }

    @MainActor
    private func openDisplayProfiles() {
        let manager = kvmDeviceManager
        guard !busy, let client = manager.glkvmClient else { return }
        profileEditor = DisplayProfileEditor(
            current: currentEdid, read: { try await client.getEDID() },
            write: { try await client.setEDID($0) },
            isCurrent: { manager.glkvmClient === client },
            didRead: { currentEdid = $0 }
        )
    }

    @MainActor
    private func syncStreamerDraft(from state: GLKVMStreamerState?) {
        guard let params = state?.params else { return }

        if focusedStreamerField != nil { return }

        if let desiredFps = params.desiredFps { streamerDesiredFps = desiredFps }
        if let quality = params.quality { streamerQuality = quality }
        if let bitrate = params.h264Bitrate { streamerH264Bitrate = bitrate }
        if let gop = params.h264Gop { streamerH264Gop = gop }
        if let zeroDelay = params.zeroDelay { streamerZeroDelay = zeroDelay }
        streamerResolution = params.resolution ?? ""
        initialResolution = streamerResolution

        streamerDesiredFpsText = String(streamerDesiredFps)
        streamerQualityText = String(streamerQuality)
        streamerH264BitrateText = String(streamerH264Bitrate)
        streamerH264GopText = String(streamerH264Gop)
    }

    @MainActor
    private func scheduleStreamerApply() {
        let client = kvmDeviceManager.glkvmClient
        applyStreamerTask?.cancel()
        applyStreamerTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, client === kvmDeviceManager.glkvmClient else { return }
            await applyStreamerParams()
        }
    }

    @MainActor
    private func applyStreamerParams() async {
        guard let client = kvmDeviceManager.glkvmClient else { return }
        guard streamerState != nil else { return }

        isApplyingStreamer = true

        let features = streamerFeatures

        let desiredFpsMin = streamerLimits?.desiredFps.min ?? 1
        let desiredFpsMax = streamerLimits?.desiredFps.max ?? 60
        let bitrateMin = streamerLimits?.h264Bitrate.min ?? 100
        let bitrateMax = streamerLimits?.h264Bitrate.max ?? 20000
        let gopMin = streamerLimits?.h264Gop.min ?? 1
        let gopMax = streamerLimits?.h264Gop.max ?? 300

        let clampedFps = clamp(streamerDesiredFps, min: desiredFpsMin, max: desiredFpsMax)
        let clampedQuality = clamp(streamerQuality, min: 0, max: 100)
        let clampedBitrate = clamp(streamerH264Bitrate, min: bitrateMin, max: bitrateMax)
        let clampedGop = clamp(streamerH264Gop, min: gopMin, max: gopMax)

        var params: [String: String] = [:]
        params["desired_fps"] = String(clampedFps)

        if features?.quality != false {
            params["quality"] = String(clampedQuality)
        }

        if features?.h264 != false {
            params["h264_bitrate"] = String(clampedBitrate)
            params["h264_gop"] = String(clampedGop)
        }

        if features?.zeroDelay != false {
            params["zero_delay"] = streamerZeroDelay ? "true" : "false"
        }

        if features?.resolution != false {
            let trimmed = streamerResolution.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                params["resolution"] = trimmed
            }
        }

        do {
            try await client.setStreamerParams(params)
            try? await Task.sleep(nanoseconds: 300_000_000)
            let st = try? await client.getStreamerState()
            streamerState = st
            syncStreamerDraft(from: st)
            isApplyingStreamer = false
        } catch {
            isApplyingStreamer = false
            recordError("Failed to apply streamer params: \(error)")
        }
    }

    @MainActor
    private func commitStreamerEditsAndApplyIfNeeded() {
        let desiredFpsMin = streamerLimits?.desiredFps.min ?? 1
        let desiredFpsMax = streamerLimits?.desiredFps.max ?? 60
        let bitrateMin = streamerLimits?.h264Bitrate.min ?? 100
        let bitrateMax = streamerLimits?.h264Bitrate.max ?? 20000
        let gopMin = streamerLimits?.h264Gop.min ?? 1
        let gopMax = streamerLimits?.h264Gop.max ?? 300

        let parsedFps = Int(streamerDesiredFpsText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? streamerDesiredFps
        let parsedQuality = Int(streamerQualityText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? streamerQuality
        let parsedBitrate = Int(streamerH264BitrateText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? streamerH264Bitrate
        let parsedGop = Int(streamerH264GopText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? streamerH264Gop

        let nextFps = clamp(parsedFps, min: desiredFpsMin, max: desiredFpsMax)
        let nextQuality = clamp(parsedQuality, min: 0, max: 100)
        let nextBitrate = clamp(parsedBitrate, min: bitrateMin, max: bitrateMax)
        let nextGop = clamp(parsedGop, min: gopMin, max: gopMax)

        let changed = nextFps != streamerDesiredFps || nextQuality != streamerQuality ||
            nextBitrate != streamerH264Bitrate || nextGop != streamerH264Gop || streamerResolution != initialResolution
        if nextFps != streamerDesiredFps { streamerDesiredFps = nextFps }
        if nextQuality != streamerQuality { streamerQuality = nextQuality }
        if nextBitrate != streamerH264Bitrate { streamerH264Bitrate = nextBitrate }
        if nextGop != streamerH264Gop { streamerH264Gop = nextGop }

        streamerDesiredFpsText = String(streamerDesiredFps)
        streamerQualityText = String(streamerQuality)
        streamerH264BitrateText = String(streamerH264Bitrate)
        streamerH264GopText = String(streamerH264Gop)

        if changed { scheduleStreamerApply() }
    }

    private var streamerResolutionSelection: Binding<String> {
        Binding(
            get: {
                if customResolution { return "custom" }
                let trimmed = streamerResolution.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { return "" }
                let presets: Set<String> = ["1920x1080", "1600x900", "1280x720", "1024x768"]
                if presets.contains(trimmed) {
                    return trimmed
                }
                return "custom"
            },
            set: { newValue in
                customResolution = newValue == "custom"
                if customResolution { return }
                streamerResolution = newValue
                scheduleStreamerApply()
            }
        )
    }

    private func clamp(_ value: Int, min: Int, max: Int) -> Int {
        if value < min { return min }
        if value > max { return max }
        return value
    }

    @MainActor
    private func refreshAudioDevices() {
        audioInputDevices = CoreAudioDevices.listInputDevices()
        audioOutputDevices = CoreAudioDevices.listOutputDevices()
    }

    @MainActor
    private func reconnectWebRTC() async {
        guard let device = kvmDeviceManager.connectedDevice else { return }

        webRTCManager.disconnect()

        do {
            try await webRTCManager.connect(to: device)
        } catch {
            await MainActor.run {
                recordError("Failed to reconnect WebRTC: \(error)")
            }
        }
    }

    private func updateConfig(_ mutate: (inout GLKVMSystemConfig) -> Void) {
        guard var config else { return }
        mutate(&config)
        self.config = config
        scheduleApply()
    }

    private func scheduleApply() {
        let client = kvmDeviceManager.glkvmClient
        let previous = applyTask
        // Cancelling ends only the wait of a save that has not started. One that has started
        // runs to its end, so the next save is compared with what the device stores after it.
        previous?.cancel()
        applyTask = Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            await previous?.value
            guard !Task.isCancelled, let client else { return }
            await Task { await apply(to: client) }.value
        }
    }

    /// Saves what the page shows when the save starts.
    @MainActor private func apply(to client: GLKVMClient) async {
        guard client === kvmDeviceManager.glkvmClient, let config, let deviceConfig else { return }
        isApplying = true
        do {
            let updated = try await client.setSystemConfig(config, changedFrom: deviceConfig)
            isApplying = false
            // A reply that arrives after another KVM was connected belongs to the old one.
            guard client === kvmDeviceManager.glkvmClient else { return }
            self.deviceConfig = updated
            self.config = pageConfig(onTopOf: updated, sent: config)
            inputManager.setGLKVMAbsoluteMouseMode(updated.isAbsoluteMouse)
            syncPlayoutPreference()
        } catch {
            // The request can have reached the device although its reply did not arrive. Ask
            // the device what it stores now, so the page shows that and the next save is
            // compared with it. If it cannot say, the page offers Try Again.
            let stored = try? await client.getSystemConfig()
            isApplying = false
            guard client === kvmDeviceManager.glkvmClient else { return }
            recordError("Failed to apply settings: \(error)")
            // The device did not answer, and a change made during this save still waits for
            // its own. That save tries again, compared with the last settings the device
            // reported, so it sends this change too.
            if stored == nil, self.config != config { return }
            self.deviceConfig = stored
            self.config = stored.map { pageConfig(onTopOf: $0, sent: config) }
            if let stored { inputManager.setGLKVMAbsoluteMouseMode(stored.isAbsoluteMouse) }
            syncPlayoutPreference()
        }
    }

    /// The video processing picker sets the playout preference when it is used. After a save
    /// the page can show another value, the device's, so the preference follows the page.
    @MainActor private func syncPlayoutPreference() {
        guard let config else { return }
        webRTCManager.setPreferLowLatencyPlayout(config.videoProcessing == "low_latency_first")
    }

    /// What the page shows after a save: the device's settings, with a change made on the page
    /// while the save was under way put back on top. That change has its own save waiting, and
    /// only it is sent, so a setting changed elsewhere in the meantime is not written back.
    @MainActor private func pageConfig(onTopOf device: GLKVMSystemConfig, sent: GLKVMSystemConfig) -> GLKVMSystemConfig {
        guard let page = config, page != sent,
              let newer = try? page.changes(from: sent),
              let merged = try? device.applying(newer) else { return device }
        return merged
    }

    @MainActor private func resetKVM() async {
        guard let client = kvmDeviceManager.glkvmClient, !isResetting else { return }
        isResetting = true
        defer { isResetting = false }
        do {
            try await client.resetHid()
            try await client.resetStreamer()
        } catch {
            await MainActor.run {
                recordError("Failed to reset: \(error)")
            }
        }
    }

    private func bindingString(
        get: @escaping (GLKVMSystemConfig) -> String,
        set: @escaping (inout GLKVMSystemConfig, String) -> Void,
        defaultValue: String
    ) -> Binding<String> {
        Binding(
            get: { config.map(get) ?? defaultValue },
            set: { newValue in
                guard config != nil, !isLoading, !isApplying else { return }
                updateConfig { set(&$0, newValue) }
            }
        )
    }

    private func bindingInt(
        get: @escaping (GLKVMSystemConfig) -> Int,
        set: @escaping (inout GLKVMSystemConfig, Int) -> Void,
        defaultValue: Int
    ) -> Binding<Int> {
        Binding(
            get: { config.map(get) ?? defaultValue },
            set: { newValue in
                guard config != nil, !isLoading, !isApplying else { return }
                updateConfig { set(&$0, newValue) }
            }
        )
    }

    private func bindingBool(
        get: @escaping (GLKVMSystemConfig) -> Bool,
        set: @escaping (inout GLKVMSystemConfig, Bool) -> Void,
        defaultValue: Bool
    ) -> Binding<Bool> {
        Binding(
            get: { config.map(get) ?? defaultValue },
            set: { newValue in
                guard config != nil, !isLoading, !isApplying else { return }
                updateConfig { set(&$0, newValue) }
            }
        )
    }

}

private struct RemoteKeyboardShortcutRow: View {
    @EnvironmentObject var inputManager: InputManager

    let action: RemoteKeyboardAction
    /// Recording stops when the settings panel is hidden.
    let isActive: Bool
    let connection: String?
    @Binding var recordingAction: RemoteKeyboardAction?

    @State private var isRecording = false
    @State private var keyMonitor: Any?
    @State private var message: String?

    private var shortcut: RemoteKeyboardShortcut? {
        inputManager.shortcuts(for: connection)[action]
    }

    private var shortcutLabel: String {
        shortcut?.displayString ?? (action.isClipboardAction ? "Menu only" : "Disabled")
    }

    private var isAvailable: Bool {
        inputManager.isRemoteKeyboardActionAvailable(action)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(action.title)
                Spacer()
                Button(isRecording ? "Press shortcut…" : shortcutLabel) {
                    if isRecording {
                        stopRecording()
                    } else {
                        startRecording()
                    }
                }
                .frame(minWidth: 110)
                .help("Click to record a new shortcut")
                .accessibilityLabel("\(action.title) shortcut")
                .accessibilityValue(isRecording ? "Recording" : shortcutLabel)

                Button(action: {
                    stopRecording()
                    message = inputManager.setRemoteKeyboardShortcut(nil, for: action, connection: connection)
                }) {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
                .disabled(shortcut == nil)
                .help(action.isClipboardAction ? "Clear shortcut and use the Clipboard menu" : "Disable")
                .accessibilityLabel("Disable \(action.title) shortcut")

                if let defaultShortcut = action.defaultShortcut {
                    Button(action: {
                        stopRecording()
                        message = inputManager.setRemoteKeyboardShortcut(defaultShortcut, for: action, connection: connection)
                    }) {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .buttonStyle(.borderless)
                    .disabled(shortcut == defaultShortcut)
                    .help("Reset to \(defaultShortcut.displayString)")
                    .accessibilityLabel("Reset \(action.title) shortcut to default")
                }
            }
            .disabled(!isAvailable || (recordingAction != nil && recordingAction != action))

            if !isAvailable {
                Text("Not available with the WebRTC input transport.")
                    .foregroundColor(.secondary)
                    .font(.caption)
            } else if let message {
                Text(message)
                    .foregroundColor(.red)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: isAvailable) { _, available in
            if !available {
                stopRecording()
            }
        }
        .onChange(of: isActive) { _, active in
            if !active {
                stopRecording()
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        guard keyMonitor == nil else { return }
        message = nil
        isRecording = true
        recordingAction = action
        // Capture the key press before menus and controls see it, so that app shortcuts
        // such as ⌘Q can be recorded (and then rejected) instead of being performed.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                handleRecording(event)
            }
            return nil
        }
    }

    private func stopRecording() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
        isRecording = false
        if recordingAction == action { recordingAction = nil }
    }

    private func handleRecording(_ event: NSEvent) {
        guard isRecording else { return }
        if event.keyCode == 53 {
            stopRecording()
            return
        }
        guard !RemoteKeyboardShortcut.isModifierKey(event.keyCode) else { return }

        let recorded = RemoteKeyboardShortcut(keyCode: event.keyCode, modifiers: event.modifierFlags)
        if recorded.modifiers.intersection([.command, .control, .option]).isEmpty {
            // Keep recording until a combination with Command, Control or Option is pressed.
            message = "Use Command, Control or Option in the shortcut."
            return
        }
        stopRecording()
        message = inputManager.setRemoteKeyboardShortcut(recorded, for: action, connection: connection)
    }
}

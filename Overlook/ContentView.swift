import SwiftUI
import Foundation
import AppKit

struct ContentView: View {
    @EnvironmentObject var webRTCManager: WebRTCManager
    @EnvironmentObject var inputManager: InputManager
    @EnvironmentObject var ocrManager: OCRManager
    @EnvironmentObject var sessionRecovery: SessionRecovery
    @EnvironmentObject var kvmDeviceManager: KVMDeviceManager
    
    @State private var deviceChoice: KVMDevice?
    private var selectedDevice: KVMDevice? {
        KVMDevice.selection(in: kvmDeviceManager.availableDevices, preferring: deviceChoice)
    }

    @State private var isConnected = false
    private var isConnecting: Bool { kvmDeviceManager.isStartingConnection }
    @State private var isOCRModeEnabled = false
    @State private var isCleanView = false
    @State private var isShowingOCRResult = false
    @State private var showingSettings = false
    @State private var settingsPage: SettingsPage = .keyboard
    @State private var showingAudio = false
    @State private var powerControls: ATXPower?
    @State private var mediaLibrary: MediaLibrary?
    @State private var selectedText = ""

    @State private var savingDeviceOnly = false
    @State private var savedDeviceAddress: String?
    @State private var showingManualConnect = false
    @State private var manualHostPort = ""
    @State private var manualPort = "443"

    @State private var manualPassword = ""

    @State private var passwordPrompt: PasswordPrompt?
    @State private var pendingPassword = ""
    @State private var pendingTwoFactorCode = ""
    @State private var pendingRememberPassword = false
    @State private var connectionErrorMessage: String?
    @State private var pendingCertificateChange: PendingCertificateChange?

    @State private var isReconnecting = false

    @State private var showingConnections = false
    @State private var didAutoOpenConnections = false

    @State private var pausedCaptureKeyboardWasEnabled: Bool?
    @State private var pausedCaptureMouseWasEnabled: Bool?
    @State private var isInputCapturePausedForUI: Bool = false

    @State private var windowRef: NSWindow?

    @State private var isFullscreen: Bool = false
    @State private var toolbarLayout: ContentControlBar.Layout = .minimal
    @State private var showFullscreenControls: Bool = false
    @State private var fullscreenHoverTask: Task<Void, Never>?

    @StateObject private var windowSizeController = WindowSizeController()

    @AppStorage("overlook.appAppearance") private var appAppearance: String = "system"

    private var preferredColorScheme: ColorScheme? {
        switch appAppearance {
        case "light":
            return .light
        case "dark":
            return .dark
        default:
            return nil
        }
    }

    private var windowTitle: String {
        guard let device = kvmDeviceManager.connectedDevice, isConnected else { return "Overlook" }
        return "Overlook – \(device.displayName)"
    }

    private func applyAppAppearance() {
        switch appAppearance {
        case "light":
            NSApp.appearance = NSAppearance(named: .aqua)
        case "dark":
            NSApp.appearance = NSAppearance(named: .darkAqua)
        default:
            NSApp.appearance = nil
        }
    }
    
    var body: some View {
        sessionPresentations(sessionCommands(sessionEvents(sessionContent)))
    }

    private var sessionContent: some View {
        ZStack(alignment: .trailing) {
            if isFullscreen {
                VideoSurfaceView(
                    isOCRModeEnabled: $isOCRModeEnabled,
                    selectedText: $selectedText,
                    isShowingOCRResult: $isShowingOCRResult,
                    isReconnecting: isReconnecting || sessionRecovery.phase == .attempting,
                    recoveryMessage: sessionRecovery.phase.message,
                    isViewOnly: isViewOnly,
                    onReconnect: {
                        reconnectToConnectedDevice()
                    }
                )
                .ignoresSafeArea()
                .allowsHitTesting(!showingSettings && !showingConnections)
            } else {
                VideoSurfaceView(
                    isOCRModeEnabled: $isOCRModeEnabled,
                    selectedText: $selectedText,
                    isShowingOCRResult: $isShowingOCRResult,
                    isReconnecting: isReconnecting || sessionRecovery.phase == .attempting,
                    recoveryMessage: sessionRecovery.phase.message,
                    isViewOnly: isViewOnly,
                    onReconnect: {
                        reconnectToConnectedDevice()
                    }
                )
                // Covers the hidden title bar in clean view. Without clean view the content
                // starts below the toolbar, so there is no safe area to ignore.
                .ignoresSafeArea()
                .allowsHitTesting(!showingSettings && !showingConnections)
            }

            if isFullscreen && !showingSettings && !showingConnections {
                fullscreenToolbar
            }

            if !isConnected && !webRTCManager.isConnecting && webRTCManager.connectFailureMessage == nil {
                Rectangle().fill(Color(nsColor: .underPageBackgroundColor).gradient).ignoresSafeArea()
                if !showingConnections {
                    VStack(spacing: 14) {
                        Image(systemName: "display.2").font(.system(size: 42)).foregroundStyle(.secondary)
                        Text("Overlook").font(.title.bold())
                        Button("Show Connections") { showingConnections = true }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            PasteProgressIndicator(isCleanView: isCleanView)

            if showingConnections {
                if isConnected {
                    Color.black.opacity(0.18)
                        .ignoresSafeArea()
                        .onTapGesture { showingConnections = false }
                }
                ConnectionsPopoverView(
                    selectedDevice: Binding(get: { selectedDevice }, set: { deviceChoice = $0 }),
                    isConnected: isConnected,
                    isScanning: kvmDeviceManager.isScanning,
                    devices: kvmDeviceManager.availableDevices,
                    connectedDevice: kvmDeviceManager.connectedDevice,
                    selectedDeviceHasSavedPassword: selectedDevice.map { kvmDeviceManager.hasSavedPassword(for: $0) } ?? false,
                    latency: webRTCManager.latency,
                    videoSize: webRTCManager.videoSize,
                    inboundVideoKbps: webRTCManager.inboundVideoKbps,
                    inboundFps: webRTCManager.inboundFps,
                    inboundVideoPlayoutDelayMs: webRTCManager.inboundVideoPlayoutDelayMs,
                    inboundVideoJitterMs: webRTCManager.inboundVideoJitterMs,
                    inboundVideoDecodeMs: webRTCManager.inboundVideoDecodeMs,
                    inboundVideoPacketsLost: webRTCManager.inboundVideoPacketsLost,
                    iceCurrentRoundTripTimeMs: webRTCManager.iceCurrentRoundTripTimeMs,
                    inboundAudioKbps: webRTCManager.inboundAudioKbps,
                    inboundAudioPlayoutDelayMs: webRTCManager.inboundAudioPlayoutDelayMs,
                    inboundAudioJitterMs: webRTCManager.inboundAudioJitterMs,
                    inboundAudioPacketsLost: webRTCManager.inboundAudioPacketsLost,
                    audioIceCurrentRoundTripTimeMs: webRTCManager.audioIceCurrentRoundTripTimeMs,
                    onScan: {
                        kvmDeviceManager.scanForDevices()
                    },
                    savedDeviceAddress: savedDeviceAddress,
                    onAddDevice: { presentDeviceForm(savingOnly: true) },
                    onToggleConnection: {
                        toggleConnection()
                    },
                    onForgetSelectedDevice: { device in
                        guard device.id.hasPrefix("saved-"),
                              kvmDeviceManager.connectedDevice?.matches(host: device.host, port: device.port) != true else { return }
                        kvmDeviceManager.forgetDevice(device)
                        if deviceChoice?.id == device.id { deviceChoice = nil }
                    },
                    onForgetSelectedPassword: { device in
                        kvmDeviceManager.forgetSavedPassword(for: device)
                    },
                    isConnecting: isConnecting,
                    onClose: { showingConnections = false },
                    onSettings: {
                        if isConnected { settingsPage = .hardware }
                        openSettings()
                    }
                )
                .frame(maxWidth: 404)
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isConnected ? .topTrailing : .center)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: showingConnections)
        .onGeometryChange(for: ContentControlBar.Layout.self) { geometry in
            ContentControlBar.Layout(width: geometry.size.width)
        } action: { layout in
            toolbarLayout = layout
        }
        .background(WindowAspectRatioSetter(videoSize: webRTCManager.videoSize, isCleanView: $isCleanView))
        .background(WindowTitleSetter(title: windowTitle, isCleanView: isCleanView,
                                      compactTitle: toolbarLayout == .minimal))
        .background(WindowReferenceSetter(window: $windowRef))
        .focusedSceneValue(\.cleanView, focusedCleanViewBinding)
        .focusedSceneValue(\.viewOnlyMode, focusedViewOnlyBinding)
        .preferredColorScheme(preferredColorScheme)
    }

    private func sessionEvents(_ content: some View) -> some View {
        windowEvents(content)
        .onAppear {
            applyAppAppearance()
            inputManager.setup(with: webRTCManager)
            webRTCManager.readVideoSourceOnline = { [weak kvmDeviceManager] in
                guard let client = kvmDeviceManager?.glkvmClient else { return nil }
                return try? await client.getStreamerState().streamer?.source?.online
            }
            inputManager.setGLKVMClient(kvmDeviceManager.glkvmClient)

            updateInputCaptureForUIOverlays()

            if !didAutoOpenConnections, !isConnected {
                didAutoOpenConnections = true
                showingConnections = true
                if let device = kvmDeviceManager.takeStartupDevice() {
                    deviceChoice = device
                    connectToDevice(device)
                }
            }
        }
        .onChange(of: recoverySignal, initial: true) { _, signal in
            if signal.interrupted { inputManager.releaseExclusiveControl(preservingPaste: true) }
            let client = kvmDeviceManager.glkvmClient
            let device = kvmDeviceManager.connectedDevice
            sessionRecovery.update(signal) { await recoverSession(device: device, client: client) }
        }
        .onChange(of: showingAudio) { _, _ in updateInputCaptureForUIOverlays() }
        .onChange(of: isOCRModeEnabled) { _, _ in updateInputCaptureForUIOverlays() }
        .onChange(of: webRTCManager.hasNoVideoSignal) { _, noSignal in
            // Selection would read the last frame, and it blocks the input that wakes the display.
            if noSignal { isOCRModeEnabled = false }
        }
        .onChange(of: kvmDeviceManager.connectedDevice?.id) { _, _ in showingAudio = false }
        .onChange(of: kvmDeviceManager.connectedDevice ?? selectedDevice) { _, target in
            webRTCManager.selectAudioDevice(target)
        }
        .onChange(of: showingSettings) { _, _ in
            updateInputCaptureForUIOverlays()
        }
        .onChange(of: showingConnections) { _, _ in
            updateInputCaptureForUIOverlays()
        }
        .onChange(of: showingManualConnect || passwordPrompt != nil || isShowingOCRResult) { _, _ in
            updateInputCaptureForUIOverlays()
        }
        .onChange(of: mediaLibrary?.id) { _, _ in
            updateInputCaptureForUIOverlays()
        }
        .onChange(of: mediaLibrary?.active) { _, active in
            if active == false {
                mediaLibrary?.close()
                mediaLibrary = nil
            }
        }
        .onChange(of: powerControls?.id) { _, _ in
            updateInputCaptureForUIOverlays()
        }
        .onChange(of: powerControls?.active) { _, active in
            if active == false { powerControls = nil }
        }
        .onChange(of: inputManager.usesExclusiveKeyboard) { _, exclusive in
            if !exclusive && isConnected && !isViewOnly {
                isInputCapturePausedForUI = true
                pausedCaptureKeyboardWasEnabled = true
                pausedCaptureMouseWasEnabled = true
            }
            updateInputCaptureForUIOverlays()
        }
        .onChange(of: inputManager.pasteErrorMessage) { _, _ in
            updateInputCaptureForUIOverlays()
        }
    }

    private func windowEvents(_ content: some View) -> some View {
        content
        .onChange(of: windowRef) { _, newValue in
            isFullscreen = newValue?.styleMask.contains(.fullScreen) ?? false
            showFullscreenControls = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
            guard let window = note.object as? NSWindow else { return }
            guard windowRef === window else { return }
            isFullscreen = true
            showFullscreenControls = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            guard let window = note.object as? NSWindow else { return }
            guard windowRef === window else { return }
            isFullscreen = false
            showFullscreenControls = false
        }
        .onReceive(kvmDeviceManager.$glkvmClient) { client in
            inputManager.setGLKVMClient(client)
        }
        .background(WindowSizeControllerAttacher(controller: windowSizeController))
        .focusedSceneObject(windowSizeController)
        .onChange(of: webRTCManager.videoSize, initial: true) { _, size in
            windowSizeController.setVideoSize(size)
        }
    }

    private func sessionCommands(_ content: some View) -> some View {
        content
        .onChange(of: kvmDeviceManager.connectedDevice?.id, initial: true) { _, _ in
            if let device = kvmDeviceManager.connectedDevice {
                deviceChoice = device
                isConnected = true
                showingConnections = false
            } else {
                if isConnected { showingConnections = true }
                isConnected = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .overlookManualConnect)) { note in
            guard windowRef?.isKeyWindow == true, !isConnecting, !showingSettings else { return }
            presentDeviceForm(savingOnly: note.object as? Bool == true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .overlookOpenSettings)) { _ in
            guard windowRef?.isKeyWindow == true else { return }
            openSettings()
        }
        .onReceive(NotificationCenter.default.publisher(for: .overlookSelectTextToCopy)) { note in
            guard let window = note.object as? NSWindow, windowRef === window, canSelectScreenText,
                  !webRTCManager.hasNoVideoSignal else { return }
            isOCRModeEnabled = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .overlookToggleCleanView)) { note in
            toggleCleanViewFromShortcut(note)
        }
        .onChange(of: appAppearance) { _, _ in
            applyAppAppearance()
        }
    }

    private func sessionPresentations(_ content: some View) -> some View {
        content
        .sheet(isPresented: $showingAudio) {
            if let device = kvmDeviceManager.connectedDevice {
                QuickAudioPanel(manager: webRTCManager, device: device)
            }
        }
        .sheet(isPresented: $showingSettings) {
            WebUISettingsPanel(isPresented: $showingSettings, page: $settingsPage,
                               settingsDevice: kvmDeviceManager.connectedDevice ?? selectedDevice) {
                showingConnections = true
                showingSettings = false
            }
        }
        .sheet(item: $mediaLibrary) { library in
            VirtualMediaPanel(library: library)
        }
        .sheet(item: $powerControls) { control in
            ATXPowerSheet(control: control)
        }
        .sheet(isPresented: $isShowingOCRResult, onDismiss: {
            isOCRModeEnabled = false
        }) {
            OCRResultView(selectedText: $selectedText)
        }
        .sheet(isPresented: $showingManualConnect) {
            ManualConnectSheet(
                isPresented: $showingManualConnect,
                hostPort: $manualHostPort,
                port: $manualPort,
                password: $manualPassword,
                savingOnly: savingDeviceOnly,
                onConnect: manualConnect
            )
        }
        .sheet(item: $passwordPrompt) { prompt in
            PasswordPromptSheet(
                password: $pendingPassword,
                twoFactorCode: $pendingTwoFactorCode,
                rememberPassword: $pendingRememberPassword,
                needsTwoFactorCode: prompt.needsTwoFactorCode,
                message: prompt.message,
                onCancel: {
                    passwordPrompt = nil
                    pendingPassword = ""
                    pendingTwoFactorCode = ""
                },
                onConnect: {
                    connectToDevice(prompt.device, password: pendingPassword, twoFactorCode: pendingTwoFactorCode, rememberPassword: pendingRememberPassword)
                    passwordPrompt = nil
                    pendingPassword = ""
                    pendingTwoFactorCode = ""
                }
            )
        }
        .alert(
            "Keyboard capture unavailable",
            isPresented: Binding(
                get: { inputManager.keyboardCaptureError != nil },
                set: { if !$0 { inputManager.keyboardCaptureError = nil } }
            )
        ) {
            Button("Open Accessibility Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(inputManager.keyboardCaptureError ?? "")
        }
        .alert(
            "Paste Failed",
            isPresented: Binding(
                get: { inputManager.pasteErrorMessage != nil },
                set: { if !$0 { inputManager.pasteErrorMessage = nil } }
            )
        ) {
            Button("OK") {
                inputManager.pasteErrorMessage = nil
            }
        } message: {
            Text(inputManager.pasteErrorMessage ?? "")
        }
        .alert(
            "Connection Failed",
            isPresented: Binding(
                get: { connectionErrorMessage != nil },
                set: { if !$0 { connectionErrorMessage = nil } }
            )
        ) {
            Button("OK") {
                connectionErrorMessage = nil
            }
        } message: {
            Text(connectionErrorMessage ?? "")
        }
        .modifier(CertificateChangeAlert(change: $pendingCertificateChange) { change in
            kvmDeviceManager.trustNewCertificate(change.mismatch)
            connectToDevice(change.device, password: change.password, twoFactorCode: change.twoFactorCode, rememberPassword: change.rememberPassword)
        })
        .toolbar {
            windowToolbar
        }
    }

    @ToolbarContentBuilder
    private var windowToolbar: some ToolbarContent {
        if !isFullscreen {
            // AppKit can leave the old, wider item in overflow until the next resize.
            // Recreate it only when crossing a layout breakpoint.
            let item = ToolbarItem(id: "viewer.\(toolbarLayout.rawValue)", placement: .automatic) { viewerToolbar }
            if #available(macOS 26.0, *) {
                item.sharedBackgroundVisibility(.hidden)
            } else {
                item
            }
        }
    }

    private var viewerToolbar: some View {
        let client = kvmDeviceManager.glkvmClient
        return ContentControlBar(
            layout: toolbarLayout, fullscreen: isFullscreen,
            connected: isConnected, connecting: isConnecting, reconnecting: isReconnecting || sessionRecovery.phase == .attempting,
            devicesOpen: showingConnections, canFit: webRTCManager.videoSize != nil,
            selectingText: isOCRModeEnabled, viewOnly: isViewOnly,
            canTypeClipboard: canSelectScreenText && !isOCRModeEnabled && inputManager.canTypeMacClipboard,
            canCopyScreenText: canSelectScreenText && !webRTCManager.hasNoVideoSignal,
            shortcuts: inputManager.remoteKeyboardShortcuts,
            microphoneOn: webRTCManager.micEnabled,
            canOpenDeviceTools: kvmDeviceManager.connectedDevice != nil && kvmDeviceManager.glkvmClient != nil
                && !isReconnecting && !isViewOnly && !showingSettings && !showingConnections
        ) { action in
            switch action {
            case .devices: showingConnections.toggle()
            case .fit: fitWindowToGuest()
            case .clean: isCleanView = true
            case .typeClipboard:
                if let client, let window = windowRef, canSelectScreenText, !isOCRModeEnabled {
                    inputManager.typeMacClipboard(in: window, to: client)
                }
            case .copyText:
                if canSelectScreenText, !webRTCManager.hasNoVideoSignal { isOCRModeEnabled.toggle() }
            case .viewOnly: setViewOnly(!isViewOnly)
            case .audio: showingAudio = true
            case .media: openMediaLibrary()
            case .power: openPowerControls()
            case .settings: openSettings()
            }
        }
    }

    private var fullscreenToolbar: some View {
        // Keep the reveal area and buttons in one hover region so moving onto a button
        // does not dismiss the bar. The rest of the video still receives pointer input.
        VStack(spacing: 0) {
            Color.clear.frame(height: 28)
            if showFullscreenControls {
                viewerToolbar
                    .padding(6)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                    .padding(.bottom, 6)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            fullscreenHoverTask?.cancel()
            if hovering {
                fullscreenHoverTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard !Task.isCancelled, isFullscreen else { return }
                    withAnimation(.easeOut(duration: 0.15)) { showFullscreenControls = true }
                }
            } else {
                withAnimation(.easeOut(duration: 0.15)) { showFullscreenControls = false }
            }
        }
        .onDisappear {
            fullscreenHoverTask?.cancel()
            showFullscreenControls = false
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func openSettings() {
        guard !showingManualConnect, passwordPrompt == nil, !isShowingOCRResult,
              powerControls == nil, mediaLibrary == nil, !isConnecting else { return }
        showingSettings = true
    }

    private func openMediaLibrary() {
        let manager = kvmDeviceManager
        let input = inputManager
        guard !input.isViewOnly, !isReconnecting, let device = manager.connectedDevice,
              let client = manager.glkvmClient, powerControls == nil, mediaLibrary == nil else { return }
        let deviceID = device.id
        input.releaseExclusiveControl()
        mediaLibrary = MediaLibrary(target: device.displayName, client: client) {
            manager.connectedDevice?.id == deviceID && manager.glkvmClient === client && !input.isViewOnly
        }
    }

    private func openPowerControls() {
        let manager = kvmDeviceManager
        let input = inputManager
        guard !input.isViewOnly, !isReconnecting, let device = manager.connectedDevice,
              let client = manager.glkvmClient else { return }
        let deviceID = device.id
        input.releaseExclusiveControl()
        powerControls = ATXPower(
            target: "\(device.displayName) (\(device.connectionString))",
            read: { try await client.getAtxState() },
            press: { try await client.performATXAction($0) },
            isCurrent: {
                manager.connectedDevice?.id == deviceID && manager.glkvmClient === client && !input.isViewOnly
            }
        )
    }

    /// Handles ⌃⌘C intercepted during keyboard capture for this window.
    private func toggleCleanViewFromShortcut(_ note: Notification) {
        if let window = note.object as? NSWindow, windowRef !== window { return }
        guard !isFullscreen else { return }
        isCleanView.toggle()
    }

    /// Not published in full screen, so the View menu item is disabled there.
    private var focusedCleanViewBinding: Binding<Bool>? {
        isFullscreen ? nil : $isCleanView
    }

    /// Published to the View menu only while connected, so the menu item is disabled otherwise.
    private var focusedViewOnlyBinding: Binding<Bool>? {
        guard isConnected else { return nil }
        return Binding(get: { inputManager.isViewOnly }, set: { setViewOnly($0) })
    }

    /// The view-only gate lives in the shared InputManager.
    private var isViewOnly: Bool {
        inputManager.isViewOnly
    }

    private func connectToDevice(_ device: KVMDevice, password: String? = nil, twoFactorCode: String? = nil,
                                 rememberPassword: Bool? = nil) {
        guard let attempt = kvmDeviceManager.beginConnectionAttempt() else { return }
        Task { @MainActor in
            defer { kvmDeviceManager.endConnectionAttempt(attempt) }
            do {
                let connectedDevice = try await kvmDeviceManager.connectToDevice(
                    device, attempt: attempt, password: password, twoFactorCode: twoFactorCode,
                    rememberPassword: rememberPassword)
                guard kvmDeviceManager.isCurrentAttempt(attempt) else { return }
                deviceChoice = connectedDevice
                isConnected = true
                showingConnections = false

                do {
                    try await kvmDeviceManager.finishConnection(to: connectedDevice, attempt: attempt, prepareInput: { client in
                        inputManager.setGLKVMClient(client)
                        inputManager.startFullInputCapture()
                    }) {
#if canImport(WebRTC)
                        // A re-login can still have the previous WebRTC session.
                        webRTCManager.disconnect()
                        try await webRTCManager.connect(to: connectedDevice)
#endif
                    }
                } catch {
                    guard kvmDeviceManager.isCurrentAttempt(attempt), !(error is CancellationError) else { return }
                    print("WebRTC connect failed (API is still connected): \(error)")
                }
            } catch let mismatch as DeviceCertificateMismatch {
                guard kvmDeviceManager.isCurrentAttempt(attempt) else { return }
                if let connected = kvmDeviceManager.connectedDevice, mismatch.concerns(connected) {
                    endSession()
                }
                pendingCertificateChange = PendingCertificateChange(device: device, password: password,
                    twoFactorCode: twoFactorCode, rememberPassword: rememberPassword, mismatch: mismatch)
            } catch {
                guard kvmDeviceManager.isCurrentAttempt(attempt), !(error is CancellationError) else { return }
                if let kvmError = error as? KVMError, kvmError.promptsForPassword {
                    // Prefill only. The password is sent when the user clicks Connect.
                    let savedPassword = kvmError == .passwordRejected ? nil : await kvmDeviceManager.savedPassword(for: device)
                    guard kvmDeviceManager.isCurrentAttempt(attempt) else { return }
                    // With 2FA, keep what was typed: the code may be what was missing or wrong.
                    pendingPassword = (kvmError.needsTwoFactorCode ? password : nil) ?? savedPassword ?? ""
                    pendingTwoFactorCode = ""
                    pendingRememberPassword = rememberPassword ?? kvmDeviceManager.hasSavedPassword(for: device)
                    passwordPrompt = PasswordPrompt(
                        device: device,
                        message: kvmError.passwordPromptMessage(for: device, prefilled: password == nil && savedPassword != nil),
                        needsTwoFactorCode: kvmError.needsTwoFactorCode)
                } else {
                    print("Failed to connect: \(error)")
                    isConnected = false
                    connectionErrorMessage = describeConnectionError(error)
                }
            }
        }
    }

    private var recoverySignal: SessionRecovery.Signal {
        let healthy = webRTCManager.isConnected && !webRTCManager.isStreamStalled &&
            !inputManager.isGLKVMWebSocketLost && !webRTCManager.signalingLost
        let lost = webRTCManager.isStreamStalled || inputManager.isGLKVMWebSocketLost ||
            (webRTCManager.hasEverConnectedToStream && !webRTCManager.isConnected) ||
            webRTCManager.signalingLost || webRTCManager.connectFailureMessage != nil
        return .init(session: kvmDeviceManager.glkvmClient.map(ObjectIdentifier.init),
                     healthy: healthy, interrupted: lost && !isReconnecting && !isConnecting)
    }

    private func recoverSession(device: KVMDevice?, client: GLKVMClient?) async -> SessionRecovery.Result {
        guard let device, let client else { return .retry }
        func current() -> Bool {
            !Task.isCancelled && kvmDeviceManager.glkvmClient === client && kvmDeviceManager.connectedDevice?.id == device.id
        }
        guard current(), !isConnecting, !isReconnecting else { return .retry }
        do {
            try await client.authCheck()
        } catch GLKVMClient.ClientError.httpError(let status, _) where status == 401 || status == 403 {
            return .attention("Your session expired. Choose Reconnect to sign in.")
        } catch is DeviceCertificateMismatch {
            return .attention("The KVM certificate changed. Choose Reconnect to review it.")
        } catch {
            return .retry
        }
        guard current() else { return .retry }
        await inputManager.reconnectGLKVMWebSocket()
        guard current() else { return .retry }
        await webRTCManager.reconnect(to: device)
        return .negotiating
    }

    /// Rebuilds the device WebSocket (input, and what keeps the streamer running) and the
    /// WebRTC session. If the device no longer accepts the session token, e.g. after kvmd
    /// restarted, it goes through the normal connect path instead, which asks for the password.
    private func reconnectToConnectedDevice() {
        guard !isConnecting, !isReconnecting, let device = kvmDeviceManager.connectedDevice else { return }
        sessionRecovery.stop()
        let client = kvmDeviceManager.glkvmClient
        isReconnecting = true
        Task { @MainActor in
            defer { isReconnecting = false }
            let rejected = if let client { await isSessionRejected(by: client) } else { false }
            guard client === kvmDeviceManager.glkvmClient else { return }
            if rejected {
                connectToDevice(device)
                return
            }
            await inputManager.reconnectGLKVMWebSocket()
            guard client === kvmDeviceManager.glkvmClient else { return }
            await webRTCManager.reconnect(to: device)
        }
    }

    /// True only if the device answered and refused the token, or presented a changed
    /// certificate (the connect path then shows the certificate warning). Other failures, such
    /// as the device still restarting, are left to the reconnect to report.
    private func isSessionRejected(by client: GLKVMClient) async -> Bool {
        do {
            try await client.authCheck()
            return false
        } catch GLKVMClient.ClientError.httpError(let statusCode, _) {
            return statusCode == 401 || statusCode == 403
        } catch is DeviceCertificateMismatch {
            return true
        } catch {
            return false
        }
    }

    private func presentDeviceForm(savingOnly: Bool) {
        guard !showingManualConnect, passwordPrompt == nil, !showingSettings,
              powerControls == nil, mediaLibrary == nil, !isConnecting else { return }
        savingDeviceOnly = savingOnly
        savedDeviceAddress = nil
        manualHostPort = ""
        manualPort = "443"
        manualPassword = ""
        showingConnections = true
        showingManualConnect = true
    }

    private func manualConnect(customName: String) {
        guard let address = KVMAddress(manualHostPort, port: manualPort) else { return }
        if savingDeviceOnly {
            let device = kvmDeviceManager.saveManualDevice(host: address.host, port: address.port, customName: customName)
            savedDeviceAddress = device.connectionString
            deviceChoice = device
            return
        }
        let device = kvmDeviceManager.addManualDevice(host: address.host, port: address.port, type: .glinetComet, customName: customName)
        deviceChoice = device

        let password = manualPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        connectToDevice(device, password: password.isEmpty ? nil : password)
    }

    private func describeConnectionError(_ error: Error) -> String {
        String(describing: error)
    }

    private func toggleConnection() {
        if isConnected {
            endSession()
        } else if let device = selectedDevice {
            connectToDevice(device)
        }
    }

    /// Closes the current session completely: video, HID, the device client and input capture.
    private func endSession() {
        sessionRecovery.stop()
        webRTCManager.disconnect(endingSession: true)

        let client = kvmDeviceManager.glkvmClient
        Task {
            try? await client?.setHidConnected(false)
        }

        kvmDeviceManager.disconnectFromDevice()
        inputManager.setGLKVMClient(nil)
        inputManager.stopFullInputCapture()
        isConnected = false
        showingConnections = true
    }
    
    private var hasViewerOverlay: Bool {
        showingAudio || showingSettings || showingConnections || showingManualConnect || passwordPrompt != nil ||
            isShowingOCRResult || mediaLibrary != nil || powerControls != nil || inputManager.pasteErrorMessage != nil
    }

    private var canSelectScreenText: Bool {
        isConnected && webRTCManager.isConnected && !isConnecting && !isReconnecting &&
            !webRTCManager.isStreamStalled && !hasViewerOverlay
    }

    @MainActor
    private func fitWindowToGuest() {
        guard let videoSize = webRTCManager.videoSize,
              videoSize.width > 0,
              videoSize.height > 0 else { return }
        guard let window = windowRef ?? NSApp.keyWindow else { return }

        let currentFrame = window.frame
        let currentLayout = window.contentLayoutRect

        let deltaW = currentFrame.size.width - currentLayout.size.width
        let deltaH = currentFrame.size.height - currentLayout.size.height

        var desiredLayoutW = CGFloat(videoSize.width)
        var desiredLayoutH = CGFloat(videoSize.height)

        if let screen = window.screen ?? NSScreen.main {
            let maxLayoutW = max(100, screen.visibleFrame.size.width - deltaW)
            let maxLayoutH = max(100, screen.visibleFrame.size.height - deltaH)
            let scale = min(1.0, maxLayoutW / desiredLayoutW, maxLayoutH / desiredLayoutH)
            desiredLayoutW = floor(desiredLayoutW * scale)
            desiredLayoutH = floor(desiredLayoutH * scale)
        }

        var newFrame = currentFrame
        newFrame.size = NSSize(width: desiredLayoutW + deltaW, height: desiredLayoutH + deltaH)
        newFrame.origin.y += currentFrame.size.height - newFrame.size.height
        // Keep the top-left corner unless the larger window would stick out of the screen.
        window.setFrame(WindowSizeController.frame(newFrame, keptOnScreenOf: window), display: true, animate: true)
    }

    /// View-only mode closes InputManager's gate, which stops keyboard and mouse capture
    /// through the regular stop paths, so no keyboard, mouse, scroll or paste input reaches
    /// the remote. Control mode resumes capture, unless an overlay currently pauses it.
    @MainActor
    private func setViewOnly(_ viewOnly: Bool) {
        guard inputManager.isViewOnly != viewOnly else { return }
        inputManager.setViewOnly(viewOnly)

        guard !viewOnly, isConnected else { return }

        if isInputCapturePausedForUI {
            pausedCaptureKeyboardWasEnabled = true
            pausedCaptureMouseWasEnabled = true
        } else {
            inputManager.startFullInputCapture()
        }
    }

    @MainActor
    private func updateInputCaptureForUIOverlays() {
        // The paste error alert counts too, so its keyboard input is not sent to the remote.
        let overlayOpen = hasViewerOverlay || isOCRModeEnabled
        if inputManager.usesExclusiveKeyboard {
            if overlayOpen && (inputManager.hasExclusiveControl || inputManager.isPasteInProgress) {
                inputManager.releaseHeldInput()
            }
            isInputCapturePausedForUI = false
            pausedCaptureKeyboardWasEnabled = nil
            pausedCaptureMouseWasEnabled = nil
            return
        }

        if overlayOpen {
            if isInputCapturePausedForUI == false {
                pausedCaptureKeyboardWasEnabled = inputManager.isKeyboardCaptureEnabled
                pausedCaptureMouseWasEnabled = inputManager.isMouseCaptureEnabled

                if inputManager.isKeyboardCaptureEnabled {
                    inputManager.stopKeyboardCapture()
                }
                if inputManager.isMouseCaptureEnabled {
                    inputManager.stopMouseCapture()
                }

                isInputCapturePausedForUI = true
            }
            return
        }

        guard isInputCapturePausedForUI else { return }

        if isConnected, !isViewOnly {
            if let wasKeyboard = pausedCaptureKeyboardWasEnabled {
                if wasKeyboard {
                    inputManager.startKeyboardCapture()
                }
            }
            if let wasMouse = pausedCaptureMouseWasEnabled {
                if wasMouse {
                    inputManager.startMouseCapture()
                }
            }
        }

        pausedCaptureKeyboardWasEnabled = nil
        pausedCaptureMouseWasEnabled = nil
        isInputCapturePausedForUI = false
    }
}

/// What the password sheet shows. Presented as the sheet's item, because a sheet shown with a
/// flag can be built from the values these had before the prompt was set up.
private struct PasswordPrompt: Identifiable {
    let id = UUID()
    let device: KVMDevice
    let message: String
    let needsTwoFactorCode: Bool
}

/// A connection stopped because the device's certificate changed, kept so that
/// "Trust New Certificate" can retry it with the same password and Remember choice.
private struct PendingCertificateChange {
    let device: KVMDevice
    let password: String?
    let twoFactorCode: String?
    let rememberPassword: Bool?
    let mismatch: DeviceCertificateMismatch
}

/// Warns that a device's certificate changed and offers to trust the new one.
/// A separate modifier keeps `ContentView.body` small enough to type-check quickly.
private struct CertificateChangeAlert: ViewModifier {
    @Binding var change: PendingCertificateChange?
    let onTrust: (PendingCertificateChange) -> Void

    func body(content: Content) -> some View {
        content.alert(
            "Device Certificate Changed",
            isPresented: Binding(
                get: { change != nil },
                set: { if !$0 { change = nil } }
            ),
            presenting: change
        ) { pending in
            Button("Trust New Certificate", role: .destructive) {
                change = nil
                onTrust(pending)
            }
            Button("Cancel", role: .cancel) {
                change = nil
            }
        } message: { pending in
            Text(pending.mismatch.warningMessage)
        }
    }
}

/// Shows the running paste with a Cancel button. It appears after a short delay, so a short
/// paste that finishes quickly does not flash it.
private struct PasteProgressIndicator: View {
    @EnvironmentObject var inputManager: InputManager
    let isCleanView: Bool

    @State private var isShown = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            if let progress = inputManager.pasteProgress {
                HStack(spacing: 10) {
                    ProgressView(
                        value: Double(progress.typedCharacters),
                        total: Double(max(progress.totalCharacters, 1))
                    )
                    .frame(width: 120)

                    Text("Pasting \(progress.typedCharacters.formatted()) of \(progress.totalCharacters.formatted()) characters")
                        .font(.callout)
                        .monospacedDigit()

                    Button("Cancel") {
                        inputManager.cancelPaste()
                    }
                    .keyboardShortcut(.cancelAction)
                    .help("Stop typing the clipboard on the remote (Esc)")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.bottom, 12)
                // Keep Escape available for a menu paste without keyboard capture.
                .opacity(isShown && !isCleanView ? 1 : 0)
                .allowsHitTesting(isShown && !isCleanView)
                .accessibilityHidden(!isShown || isCleanView)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: inputManager.pasteProgress == nil) {
            isShown = false
            guard inputManager.pasteProgress != nil else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                isShown = true
            }
        }
    }
}

private struct WindowReferenceSetter: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = WindowChangeObservingView(frame: .zero)
        view.onWindowChange = { [binding = $window] w in
            report(w, to: binding)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        report(nsView.window, to: $window)
    }

    /// The first update runs before the view is in a window, and later updates are not
    /// guaranteed, so the window is also reported when the view moves into one.
    private func report(_ w: NSWindow?, to binding: Binding<NSWindow?>) {
        guard let w, binding.wrappedValue !== w else { return }
        DispatchQueue.main.async {
            binding.wrappedValue = w
        }
    }

    private final class WindowChangeObservingView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }
}

private struct WindowAspectRatioSetter: NSViewRepresentable {
    let videoSize: CGSize?
    @Binding var isCleanView: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let window = nsView.window else { return }

        if context.coordinator.didConfigureWindow == false {
            context.coordinator.didConfigureWindow = true
            let coordinator = context.coordinator
            DispatchQueue.main.async {
                window.titlebarAppearsTransparent = false
                window.styleMask.remove(.fullSizeContentView)
                coordinator.attach(to: window)
            }
        }

        context.coordinator.cleanViewBinding = $isCleanView
        if context.coordinator.isCleanViewApplied != isCleanView {
            let coordinator = context.coordinator
            let requested = isCleanView
            // Read the frame now: SwiftUI can still adjust the window size for this update
            // before the deferred change runs.
            let frame = window.frame
            DispatchQueue.main.async {
                if requested {
                    coordinator.enterCleanView(window: window, frameBeforeChange: frame)
                } else {
                    coordinator.exitCleanView(window: window, videoFrame: frame)
                }
                // Clean view is refused in full screen; keep the toggle in sync with the window.
                if coordinator.isCleanViewApplied != requested {
                    coordinator.cleanViewBinding?.wrappedValue = coordinator.isCleanViewApplied
                }
            }
        }

        guard let videoSize, videoSize.width > 0, videoSize.height > 0 else {
            if context.coordinator.lastAspect != nil {
                context.coordinator.lastAspect = nil
                context.coordinator.didInitialResizeForAspect = false
                context.coordinator.videoAspect = nil
            }
            return
        }

        let aspect = NSSize(width: videoSize.width, height: videoSize.height)
        if let last = context.coordinator.lastAspect {
            let dw = abs(last.width - aspect.width)
            let dh = abs(last.height - aspect.height)
            if dw < 1, dh < 1 {
                return
            }
        }

        context.coordinator.lastAspect = aspect
        context.coordinator.videoAspect = Double(aspect.width / aspect.height)

        if context.coordinator.didInitialResizeForAspect == false {
            context.coordinator.didInitialResizeForAspect = true

            let currentFrame = window.frame
            let currentLayout = context.coordinator.videoLayoutSize(of: window)
            let deltaH = currentFrame.size.height - currentLayout.height

            if currentLayout.width > 0 {
                let desiredLayoutHeight = currentLayout.width * (aspect.height / aspect.width)
                if desiredLayoutHeight.isFinite, desiredLayoutHeight > 0 {
                    var newFrame = currentFrame
                    newFrame.size.height = desiredLayoutHeight + deltaH
                    DispatchQueue.main.async {
                        window.setFrame(newFrame, display: true)
                    }
                }
            }
        }
    }

    final class Coordinator: NSObject {
        var lastAspect: NSSize?
        var didInitialResizeForAspect: Bool = false
        var didConfigureWindow: Bool = false

        weak var window: NSWindow?
        weak var forwardedDelegate: NSWindowDelegate?
        var videoAspect: Double?

        private var storedWindowedTitlebarAppearsTransparent: Bool?
        private var storedWindowedStyleMaskHadFullSizeContentView: Bool?
        private var storedWindowedTitleVisibility: NSWindow.TitleVisibility?
        private var storedWindowedToolbarIsVisible: Bool?

        /// Window state saved when entering clean view and restored when leaving it.
        private struct CleanViewRestoreState {
            /// Where the video sat inside the window frame with chrome, in window coordinates,
            /// and how much larger the frame was than the video area.
            let videoOrigin: NSPoint
            let chromeSize: NSSize
            let styleMaskHadFullSizeContentView: Bool
            let titlebarAppearsTransparent: Bool
            let titleVisibility: NSWindow.TitleVisibility
            let toolbarIsVisible: Bool?
            let hasShadow: Bool
            let isMovable: Bool
        }

        private var cleanViewRestoreState: CleanViewRestoreState?
        var cleanViewBinding: Binding<Bool>?

        var isCleanViewApplied: Bool {
            cleanViewRestoreState != nil
        }

        /// The window area used by the video. In clean view it includes the hidden title bar.
        func videoLayoutSize(of window: NSWindow) -> NSSize {
            isCleanViewApplied ? window.frame.size : window.contentLayoutRect.size
        }

        func attach(to window: NSWindow) {
            if self.window === window {
                return
            }

            self.window = window
            forwardedDelegate = window.delegate
            window.delegate = self

            if storedWindowedTitlebarAppearsTransparent == nil {
                storedWindowedTitlebarAppearsTransparent = window.titlebarAppearsTransparent
                storedWindowedStyleMaskHadFullSizeContentView = window.styleMask.contains(.fullSizeContentView)
                storedWindowedTitleVisibility = window.titleVisibility
                storedWindowedToolbarIsVisible = window.toolbar?.isVisible
            }
        }

        private func applyFullscreenChrome(window: NSWindow) {
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.toolbar?.isVisible = false
            if #available(macOS 11.0, *) {
                window.titlebarSeparatorStyle = .none
            }
        }

        private func restoreWindowedChrome(window: NSWindow) {
            if let stored = storedWindowedTitlebarAppearsTransparent {
                window.titlebarAppearsTransparent = stored
            }
            if let hadFullSize = storedWindowedStyleMaskHadFullSizeContentView {
                if hadFullSize {
                    window.styleMask.insert(.fullSizeContentView)
                } else {
                    window.styleMask.remove(.fullSizeContentView)
                }
            }
            if let stored = storedWindowedTitleVisibility {
                window.titleVisibility = stored
            }
            if let stored = storedWindowedToolbarIsVisible {
                window.toolbar?.isVisible = stored
            }
            if #available(macOS 11.0, *) {
                window.titlebarSeparatorStyle = .automatic
            }
        }

        /// Clean view hides all window chrome so only the video is visible: title bar, title,
        /// traffic lights, toolbar and shadow. The window keeps its title bar style bit so it
        /// can still become key, stays resizable by its edges, and keeps the video at the same
        /// place on screen. Only window properties change, so the stream and session are
        /// untouched. Leaving clean view restores the saved chrome around the video's current
        /// position and size.
        func enterCleanView(window: NSWindow, frameBeforeChange: NSRect) {
            guard cleanViewRestoreState == nil,
                  window.styleMask.contains(.fullScreen) == false else { return }

            let layout = window.contentLayoutRect
            let chromeSize = NSSize(
                width: window.frame.width - layout.width,
                height: window.frame.height - layout.height
            )
            let videoFrame = NSRect(
                x: frameBeforeChange.minX + layout.minX,
                y: frameBeforeChange.minY + layout.minY,
                width: frameBeforeChange.width - chromeSize.width,
                height: frameBeforeChange.height - chromeSize.height
            )

            cleanViewRestoreState = CleanViewRestoreState(
                videoOrigin: layout.origin,
                chromeSize: chromeSize,
                styleMaskHadFullSizeContentView: window.styleMask.contains(.fullSizeContentView),
                titlebarAppearsTransparent: window.titlebarAppearsTransparent,
                titleVisibility: window.titleVisibility,
                toolbarIsVisible: window.toolbar?.isVisible,
                hasShadow: window.hasShadow,
                isMovable: window.isMovable
            )

            window.toolbar?.isVisible = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            if #available(macOS 11.0, *) {
                window.titlebarSeparatorStyle = .none
            }
            setStandardWindowButtonsHidden(true, window: window)
            window.hasShadow = false
            // The hidden title bar still moves the window when dragged, even where the video
            // view lies on top of it. Drags there must go to the remote instead.
            window.isMovable = false
            window.setFrame(videoFrame, display: true)
        }

        /// Restores the chrome. With a `videoFrame` (the clean window's frame), the chrome is
        /// added around it so the video keeps its place and size, mirroring how entering works.
        func exitCleanView(window: NSWindow, videoFrame: NSRect?) {
            guard let state = cleanViewRestoreState else { return }
            cleanViewRestoreState = nil

            window.hasShadow = state.hasShadow
            window.isMovable = state.isMovable
            setStandardWindowButtonsHidden(false, window: window)
            if state.styleMaskHadFullSizeContentView == false {
                window.styleMask.remove(.fullSizeContentView)
            }
            window.titleVisibility = state.titleVisibility
            window.titlebarAppearsTransparent = state.titlebarAppearsTransparent
            if #available(macOS 11.0, *) {
                window.titlebarSeparatorStyle = .automatic
            }
            if let visible = state.toolbarIsVisible {
                window.toolbar?.isVisible = visible
            }
            guard let videoFrame else { return }

            var frame = NSRect(
                x: videoFrame.minX - state.videoOrigin.x,
                y: videoFrame.minY - state.videoOrigin.y,
                width: videoFrame.width + state.chromeSize.width,
                height: videoFrame.height + state.chromeSize.height
            )
            // Keep the returning title bar below the menu bar when the video touches the top.
            if let visible = window.screen?.visibleFrame, frame.maxY > visible.maxY {
                frame.origin.y = max(visible.maxY - frame.height, visible.minY)
            }
            window.setFrame(frame, display: true)
        }

        private func setStandardWindowButtonsHidden(_ hidden: Bool, window: NSWindow) {
            for type: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(type)?.isHidden = hidden
            }
        }

        private func adjustFrameToVideoAspect(window: NSWindow) {
            guard let aspect = videoAspect, aspect.isFinite, aspect > 0 else { return }

            let currentFrame = window.frame
            let currentLayout = videoLayoutSize(of: window)

            let deltaH = currentFrame.size.height - currentLayout.height

            guard currentLayout.width > 0 else { return }

            let desiredLayoutH = currentLayout.width / aspect
            guard desiredLayoutH.isFinite, desiredLayoutH > 0 else { return }

            var newFrame = currentFrame
            newFrame.size.height = desiredLayoutH + deltaH
            newFrame.origin.y += currentFrame.size.height - newFrame.size.height
            window.setFrame(newFrame, display: true, animate: false)
        }
    }
}

extension WindowAspectRatioSetter.Coordinator: NSWindowDelegate {
    override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) {
            return true
        }
        return forwardedDelegate?.responds(to: aSelector) ?? false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        forwardedDelegate
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard let aspect = videoAspect else { return frameSize }

        let currentFrame = sender.frame.size
        let currentLayout = videoLayoutSize(of: sender)

        let deltaW = currentFrame.width - currentLayout.width
        let deltaH = currentFrame.height - currentLayout.height

        let proposedLayoutW = frameSize.width - deltaW
        let proposedLayoutH = frameSize.height - deltaH

        guard proposedLayoutW > 0, proposedLayoutH > 0 else { return frameSize }

        let dw = abs(frameSize.width - currentFrame.width)
        let dh = abs(frameSize.height - currentFrame.height)

        let constrained: NSSize
        if dw >= dh {
            let desiredLayoutH = proposedLayoutW / aspect
            constrained = NSSize(width: frameSize.width, height: desiredLayoutH + deltaH)
        } else {
            let desiredLayoutW = proposedLayoutH * aspect
            constrained = NSSize(width: desiredLayoutW + deltaW, height: frameSize.height)
        }

        if let forwardedDelegate,
           forwardedDelegate.responds(to: #selector(NSWindowDelegate.windowWillResize(_:to:))) {
            return forwardedDelegate.windowWillResize?(sender, to: constrained) ?? constrained
        }

        return constrained
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        // Full screen can still be requested from the View menu while in clean view. Bring the
        // chrome back first; macOS restores the window frame when full screen ends.
        if let window = notification.object as? NSWindow, isCleanViewApplied {
            exitCleanView(window: window, videoFrame: nil)
            cleanViewBinding?.wrappedValue = false
        }
        forwardedDelegate?.windowWillEnterFullScreen?(notification)
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else {
            forwardedDelegate?.windowDidEnterFullScreen?(notification)
            return
        }
        applyFullscreenChrome(window: window)
        forwardedDelegate?.windowDidEnterFullScreen?(notification)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else {
            forwardedDelegate?.windowDidExitFullScreen?(notification)
            return
        }
        restoreWindowedChrome(window: window)

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.adjustFrameToVideoAspect(window: window)
        }

        forwardedDelegate?.windowDidExitFullScreen?(notification)
    }
}

private struct WindowTitleSetter: NSViewRepresentable {
    let title: String
    let isCleanView: Bool
    let compactTitle: Bool

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let window = nsView.window else { return }
        DispatchQueue.main.async {
            if window.title != title {
                window.title = title
            }
            if !window.styleMask.contains(.fullScreen), !isCleanView {
                window.titleVisibility = compactTitle ? .hidden : .visible
            }
        }
    }
}

struct ConnectionsPopoverView: View {
    @Binding var selectedDevice: KVMDevice?

    let isConnected: Bool
    let isScanning: Bool
    let devices: [KVMDevice]
    let connectedDevice: KVMDevice?
    let selectedDeviceHasSavedPassword: Bool
    let latency: Int

    let videoSize: CGSize?
    let inboundVideoKbps: Int?
    let inboundFps: Double?
    let inboundVideoPlayoutDelayMs: Int?
    let inboundVideoJitterMs: Int?
    let inboundVideoDecodeMs: Int?
    let inboundVideoPacketsLost: Int?
    let iceCurrentRoundTripTimeMs: Int?

    let inboundAudioKbps: Int?
    let inboundAudioPlayoutDelayMs: Int?
    let inboundAudioJitterMs: Int?
    let inboundAudioPacketsLost: Int?
    let audioIceCurrentRoundTripTimeMs: Int?

    let onScan: () -> Void
    let savedDeviceAddress: String?
    let onAddDevice: () -> Void
    let onToggleConnection: () -> Void
    let onForgetSelectedDevice: (KVMDevice) -> Void
    let onForgetSelectedPassword: (KVMDevice) -> Void

    let isConnecting: Bool
    let onClose: () -> Void
    let onSettings: () -> Void

    @State private var showStatistics = false
    @State private var forgettingDevice: KVMDevice?
    @State private var forgettingPassword: KVMDevice?

    private var otherActiveDevice: KVMDevice? {
        guard let connectedDevice, connectedDevice.id != selectedDevice?.id else { return nil }
        return connectedDevice
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            panel.fixedSize(horizontal: false, vertical: true)
            ScrollView { panel }
        }
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.16), radius: 22, y: 8)
        .alert("Forget this device?", isPresented: pending($forgettingDevice), presenting: forgettingDevice) { device in
            Button("Cancel", role: .cancel) {}
            Button("Forget Device", role: .destructive) { onForgetSelectedDevice(device) }
        } message: { device in
            Text("This removes \(device.displayName) and its saved sign-in information and certificate from this Mac.")
        }
        .alert("Forget saved password?", isPresented: pending($forgettingPassword), presenting: forgettingPassword) { device in
            Button("Cancel", role: .cancel) {}
            Button("Forget Password", role: .destructive) { onForgetSelectedPassword(device) }
        } message: { device in
            Text("The password for \(device.displayName) will be removed from Keychain. The device will stay in the list.")
        }
    }

    private func pending(_ device: Binding<KVMDevice?>) -> Binding<Bool> {
        Binding(get: { device.wrappedValue != nil }, set: { if !$0 { device.wrappedValue = nil } })
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "display.2")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Connections").font(.title2.bold())
                    HStack(spacing: 6) {
                        Circle().fill(isConnected ? Color.green : Color.secondary).frame(width: 7, height: 7)
                        Text(isConnected ? "Connected" : isConnecting ? "Connecting…" : "Disconnected")
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
                Spacer()
                if !isConnected {
                    Button(action: onSettings) { Image(systemName: "gearshape") }
                        .disabled(isConnecting).accessibilityLabel("Settings").help("Open Settings")
                }
                Button(action: onClose) { Image(systemName: "xmark.circle.fill").font(.title3) }
                    .keyboardShortcut(.cancelAction).accessibilityLabel("Close connections").help("Close")
            }
            .buttonStyle(.borderless)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Devices").font(.headline)
                    Spacer()
                    Button(action: onScan) {
                        Label(isScanning ? "Scanning…" : "Scan", systemImage: "arrow.clockwise")
                    }
                    .disabled(isScanning || isConnecting)
                    Button(action: onAddDevice) { Label("Add Device…", systemImage: "plus") }
                        .disabled(isConnecting)
                }
                if let savedDeviceAddress {
                    Label("Saved \(savedDeviceAddress)", systemImage: "checkmark.circle.fill")
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            deviceSelection
            if isConnected {
                if let active = otherActiveDevice {
                    Label("Connected to \(active.displayName)", systemImage: "display")
                        .font(.headline).lineLimit(1).help(active.connectionString)
                }
                statistics
                HStack(spacing: 8) {
                    Button(action: onSettings) { Label("KVM Hardware…", systemImage: "cpu") }
                        .help("Hardware settings for the connected KVM")
                    Button(action: onToggleConnection) {
                        Text(otherActiveDevice.map { "Disconnect from \($0.displayName)" } ?? "Disconnect")
                            .lineLimit(1).frame(maxWidth: .infinity)
                    }
                }
                .controlSize(.large)
            } else {
                if selectedDevice != nil {
                    Button(action: onToggleConnection) {
                        HStack(spacing: 8) {
                            if isConnecting { ProgressView().controlSize(.small) }
                            Text(isConnecting ? "Connecting…" : "Connect").fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(isConnecting)
                }
            }
        }
        .padding(22)
    }

    @ViewBuilder private var deviceSelection: some View {
        if let device = selectedDevice {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    ConnectionDevicePicker(devices: devices, selection: $selectedDevice)
                        .frame(maxWidth: .infinity)
                    RenameConnectionButton(device: device).fixedSize()
                    let canForget = device.id.hasPrefix("saved-") && device.id != connectedDevice?.id
                    if canForget || selectedDeviceHasSavedPassword {
                        Menu {
                            if selectedDeviceHasSavedPassword {
                                Button("Forget Password…") { forgettingPassword = device }
                            }
                            if canForget {
                                Button("Forget Device…", role: .destructive) { forgettingDevice = device }
                            }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("Manage device").accessibilityLabel("Manage device")
                    }
                }
                HStack {
                    Text(device.connectionString).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(device.connectionString)
                    Spacer()
                    if selectedDeviceHasSavedPassword {
                        Label("Password saved", systemImage: "key").fixedSize()
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
                AutomaticConnectionToggle(device: device)
            }
            .disabled(isConnecting)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(isScanning ? "Looking for devices…" : "No devices available").font(.headline)
                Text("Scan the network or choose Add Device to enter a KVM address.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var statistics: some View {
        VStack(spacing: 12) {
            if let size = videoSize {
                statistic("Resolution", "\(Int(size.width)) × \(Int(size.height))")
            }
            if let fps = inboundFps { statistic("Frame rate", "\(Int(fps.rounded())) fps") }
            statistic("Latency", "\(latency) ms")
            Divider()
            DisclosureGroup(isExpanded: $showStatistics) {
                VStack(spacing: 8) {
                    metric("Video bitrate", inboundVideoKbps, "kbps")
                    metric("Playout delay", inboundVideoPlayoutDelayMs)
                    metric("Jitter", inboundVideoJitterMs)
                    metric("Decode time", inboundVideoDecodeMs)
                    metric("Packets lost", inboundVideoPacketsLost, "")
                    metric("Round trip (ICE)", iceCurrentRoundTripTimeMs)
                    if [inboundAudioKbps, inboundAudioPlayoutDelayMs, inboundAudioJitterMs,
                        inboundAudioPacketsLost, audioIceCurrentRoundTripTimeMs].contains(where: { $0 != nil }) {
                        Divider()
                        metric("Audio bitrate", inboundAudioKbps, "kbps")
                        metric("Audio playout delay", inboundAudioPlayoutDelayMs)
                        metric("Audio jitter", inboundAudioJitterMs)
                        metric("Audio packets lost", inboundAudioPacketsLost, "")
                        metric("Audio round trip", audioIceCurrentRoundTripTimeMs)
                    }
                }
                .padding(.top, 8).font(.callout)
            } label: {
                Text("Stream details")
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation { showStatistics.toggle() }
                    }
            }
        }
        .monospacedDigit()
    }

    @ViewBuilder private func metric(_ title: String, _ value: Int?, _ unit: String = "ms") -> some View {
        if let value { statistic(title, unit.isEmpty ? String(value) : "\(value) \(unit)") }
    }

    private func statistic(_ label: String, _ reading: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(reading)
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(WebRTCManager())
        .environmentObject(InputManager())
        .environmentObject(OCRManager())
        .environmentObject(KVMDeviceManager())
        .environmentObject(SessionRecovery())
}

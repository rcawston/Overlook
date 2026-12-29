import SwiftUI
#if canImport(WebRTC)
import WebRTC
#endif
import Vision
import Network

@main
struct OverlookApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appDelegate.webRTCManager)
                .environmentObject(appDelegate.inputManager)
                .environmentObject(appDelegate.ocrManager)
                .environmentObject(appDelegate.kvmDeviceManager)
                .environmentObject(appDelegate.sessionRecovery)
                .environmentObject(appDelegate.updates)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unifiedCompact)
        .windowResizability(.automatic)
        .commands {
            CommandGroup(after: .appInfo) {
                UpdateCheckButton(updates: appDelegate.updates, input: appDelegate.inputManager)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    NotificationCenter.default.post(name: .overlookOpenSettings, object: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            WindowSizeCommands()
            CleanViewCommands()
            InputModeCommands()
        }
    }
}

struct UpdateCheckButton: View {
    @ObservedObject var updates: AppUpdates
    let input: InputManager

    var body: some View {
        if updates.isAvailable {
            Button(updates.menuTitle) {
                input.releaseExclusiveControl()
                updates.checkForUpdates()
            }
            .disabled(!updates.canCheck)
        }
    }
}

extension Notification.Name {
    static let overlookManualConnect = Notification.Name("overlook.manualConnect")
    static let overlookOpenSettings = Notification.Name("overlook.openSettings")
}

struct CleanViewKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

struct ViewOnlyModeKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

extension FocusedValues {
    /// The focused window's clean-view flag. Not published while that window is in full screen.
    var cleanView: Binding<Bool>? {
        get { self[CleanViewKey.self] }
        set { self[CleanViewKey.self] = newValue }
    }

    /// The view-only flag of the connection. Only published while the focused window is connected.
    var viewOnlyMode: Binding<Bool>? {
        get { self[ViewOnlyModeKey.self] }
        set { self[ViewOnlyModeKey.self] = newValue }
    }
}

struct CleanViewCommands: Commands {
    @FocusedBinding(\.cleanView) private var isCleanView: Bool?

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Divider()
            // ⌃⌘C is also intercepted by InputManager while keyboard capture is active,
            // because the capture monitor consumes key events before menu key equivalents.
            Toggle("Clean View", isOn: Binding(
                get: { isCleanView ?? false },
                set: { isCleanView = $0 }
            ))
            .keyboardShortcut("c", modifiers: [.command, .control])
            .disabled(isCleanView == nil)
        }
    }
}

struct InputModeCommands: Commands {
    @FocusedBinding(\.viewOnlyMode) private var isViewOnly: Bool?

    var body: some Commands {
        // Shares the section that CleanViewCommands opens with its divider.
        CommandGroup(after: .toolbar) {
            // ⌘⇧M is also intercepted by InputManager while keyboard capture is active,
            // because the capture monitor consumes key events before menu key equivalents.
            Toggle("View Only", isOn: Binding(
                get: { isViewOnly ?? false },
                set: { newValue in
                    // Holding ⌘⇧M must not flip the mode back and forth.
                    if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
                    isViewOnly = newValue
                }
            ))
            .keyboardShortcut("m", modifiers: [.command, .shift])
            .disabled(isViewOnly == nil)
        }
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    var menuBarAgent: MenuBarAgent?

    let webRTCManager = WebRTCManager()
    let inputManager = InputManager()
    let ocrManager = OCRManager()
    let kvmDeviceManager = KVMDeviceManager()
    let sessionRecovery = SessionRecovery()
    let updates = AppUpdates()
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBarAgent = MenuBarAgent(
            kvmDeviceManager: kvmDeviceManager,
            webRTCManager: webRTCManager,
            inputManager: inputManager,
            showMainWindow: { [weak self] in
                self?.showMainWindow()
            }
        )
        menuBarAgent?.setup()
        updates.start()
        
        // Configure app for KVM control
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // A pending update has a hidden window that can become key. Never restore it as the viewer.
        let windows = NSApp.windows.filter { !AppUpdates.ownsWindow($0) }
        let candidate = windows.first(where: { $0.canBecomeKey && $0.isVisible }) ?? windows.first(where: { $0.canBecomeKey })
        candidate?.makeKeyAndOrderFront(nil)
    }
    
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        menuBarAgent?.cleanup()
        return .terminateNow
    }
}

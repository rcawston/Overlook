import AppKit
import Combine
import Sparkle

/// One updater for all viewer windows. Only the release workflow supplies both settings.
@MainActor
final class AppUpdates: NSObject, ObservableObject, @preconcurrency SPUStandardUserDriverDelegate {
    @Published private var controller: SPUStandardUpdaterController?
    @Published private(set) var canCheck = false
    @Published private(set) var updateAvailable = false
    @Published private(set) var checksAutomatically = false
    @Published private(set) var lastCheck: Date?

    var isAvailable: Bool { controller != nil }
    var menuTitle: String { updateAvailable ? "Update Available…" : "Check for Updates…" }

    static func ownsWindow(_ window: NSWindow) -> Bool {
        guard let controller = window.windowController else { return false }
        return Bundle(for: type(of: controller)) == Bundle(for: SPUStandardUpdaterController.self)
    }

    static func isConfigured(_ info: [String: Any]) -> Bool {
        guard let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
              let feed = info["SUFeedURL"] as? String, let url = URL(string: feed) else { return false }
        return url.scheme == "https" && url.host == "github.com" &&
            url.path.hasSuffix("/releases/latest/download/appcast.xml")
    }

    func start() {
        #if !DEBUG
        guard controller == nil, Self.isConfigured(Bundle.main.infoDictionary ?? [:]) else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil,
                                                      userDriverDelegate: self)
        let updater = controller.updater
        do {
            try updater.start()
        } catch {
            NSLog("Could not start Overlook updates: %@", error.localizedDescription)
            return
        }
        self.controller = controller
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checksAutomatically)
        updater.publisher(for: \.lastUpdateCheckDate).assign(to: &$lastCheck)
        #endif
    }

    func setAutomaticChecks(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
    }

    func checkForUpdates() {
        guard let controller, controller.updater.canCheckForUpdates else { return }
        // A manual check also brings a pending scheduled update into focus.
        controller.checkForUpdates(nil)
    }

    // Never let a scheduled alert take focus from the remote, even at launch.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                             andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                  state: SPUUserUpdateState) {
        updateAvailable = !handleShowingUpdate
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        updateAvailable = false
    }

    func standardUserDriverWillFinishUpdateSession() {
        updateAvailable = false
    }
}

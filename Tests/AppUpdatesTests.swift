import AppKit
import Sparkle

private final class StartupObserver: NSObject, SPUUpdaterDelegate {
    var declinedScheduling = false

    func updaterWillNotScheduleUpdateCheck(_ updater: SPUUpdater) {
        declinedScheduling = true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        fatalError("Fixture check failed: \(error as NSError)")
    }
}

/// Run in the disposable bundle created by check-updates.sh, never in the viewer.
@main
struct AppUpdatesTests {
    @MainActor static func main() {
        let bundle = Bundle.main
        let id = bundle.bundleIdentifier!
        precondition(id.hasPrefix("org.overlook.tests."))
        defer { UserDefaults.standard.removePersistentDomain(forName: id) }
        let info = bundle.infoDictionary!
        precondition(info["SUEnableAutomaticChecks"] as? Bool == false)
        precondition(info["SUAllowsAutomaticUpdates"] as? Bool == false)
        for key in ["SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed", "SURequireFeedBundleIdentifier"] {
            precondition(info[key] as? Bool == true)
        }

        _ = NSApplication.shared
        let updates = AppUpdates()
        if CommandLine.arguments.contains("--scheduled") {
            // Exercise Sparkle's actual background check without contacting GitHub.
            precondition((info["SUFeedURL"] as? String)?.hasPrefix("http://127.0.0.1:") == true)
            let observer = StartupObserver()
            let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: observer,
                                                          userDriverDelegate: updates)
            try! controller.updater.start()
            waitUntil { observer.declinedScheduling }
            precondition(controller.updater.lastUpdateCheckDate == nil)
            precondition(!NSApp.windows.contains(where: { $0.isVisible }))
            controller.updater.automaticallyChecksForUpdates = true
            controller.updater.checkForUpdatesInBackground()
            waitUntil { updates.updateAvailable }
            precondition(updates.menuTitle == "Update Available…")
            precondition(controller.updater.canCheckForUpdates)
            precondition(!NSApp.windows.contains(where: { $0.isVisible }))
            // “Show Overlook” must not pick Sparkle's hidden alert as the viewer.
            precondition(!NSApp.windows.contains { $0.canBecomeKey && !AppUpdates.ownsWindow($0) })
            guard let alert = NSApp.windows.first(where: { AppUpdates.ownsWindow($0) }) else {
                fatalError("Expected Sparkle to prepare the update window")
            }
            checkKeyboardFocus(alert: alert)
            updates.standardUserDriverWillFinishUpdateSession()
            precondition(!updates.updateAvailable)
            print("Scheduled update reached the menu without showing a window.")
            return
        }
        updates.start()
        precondition(!updates.checksAutomatically && !updates.updateAvailable)
        if CommandLine.arguments.contains("--unconfigured") {
            precondition(!updates.isAvailable && !updates.canCheck)
            print("Local build has no updater.")
            return
        }

        precondition(updates.isAvailable && updates.canCheck)
        precondition(updates.supportsGentleScheduledUpdateReminders)
        precondition(updates.menuTitle == "Check for Updates…")
        var invalid = info
        invalid["SUFeedURL"] = "https://example.invalid/releases/latest/download/appcast.xml"
        precondition(!AppUpdates.isConfigured(invalid))
        invalid = info
        invalid["SUPublicEDKey"] = ""
        precondition(!AppUpdates.isConfigured(invalid))

        // Change the real Sparkle preference synchronously, before its first scheduled cycle.
        for enabled in [true, false] {
            updates.setAutomaticChecks(enabled)
            precondition(updates.checksAutomatically == enabled)
            precondition(UserDefaults.standard.bool(forKey: "SUEnableAutomaticChecks") == enabled)
        }
        print("Manual checks, opt-in and opt-out passed.")
    }

    @MainActor private static func checkKeyboardFocus(alert: NSWindow) {
        let focus = ViewerKeyboardFocus()
        let viewer = NSWindow()
        let otherViewer = NSWindow()
        focus.register(viewer)
        focus.register(otherViewer)
        // Simulate key-window transitions without activating the app or sending system events.
        precondition(focus.accepts(eventWindow: viewer, keyWindow: viewer))
        precondition(!focus.accepts(eventWindow: alert, keyWindow: alert))
        precondition(!focus.accepts(eventWindow: nil, keyWindow: alert))
        precondition(!focus.accepts(eventWindow: viewer, keyWindow: alert))
        precondition(!focus.accepts(eventWindow: alert, keyWindow: viewer))
        precondition(!focus.accepts(eventWindow: viewer, keyWindow: nil))
        precondition(!focus.accepts(eventWindow: viewer, keyWindow: otherViewer))
        precondition(focus.accepts(eventWindow: nil, keyWindow: otherViewer))
        precondition(focus.accepts(eventWindow: viewer, keyWindow: viewer))
        print("Sparkle keys stayed local and viewer routing resumed on focus return.")
    }

    @MainActor private static func waitUntil(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(10)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        precondition(condition(), "Timed out waiting for an updater callback")
    }
}

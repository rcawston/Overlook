import Foundation

private actor TestCredentials: DeviceCredentialStoring {
    private(set) var deleted: [String] = []

    func delete(_ kind: Kind, account: String) {
        deleted.append("\(kind.rawValue) \(account)")
    }

    func read(_ kind: Kind, account: String) -> String? { preconditionFailure("Unexpected read") }
    func save(_ value: String, as kind: Kind, account: String) -> Bool { preconditionFailure("Unexpected save") }
    func accounts(of kind: Kind) -> Set<String> { preconditionFailure("Unexpected enumeration") }
}

@main
struct DeviceSelectionTests {
    @MainActor static func main() async {
        func device(_ id: String, _ host: String, port: Int = 443) -> KVMDevice {
            KVMDevice(id: id, name: id, host: host, port: port, type: .glinetComet,
                      authToken: "", capabilities: [])
        }
        let first = device("saved-a", "a.example")
        let second = device("saved-b", "b.example")
        let discovered = device("discovered-b", second.host)
        let otherPort = device("other-port", second.host, port: 8443)
        var renamed = second
        renamed.name = "Updated name"

        precondition(KVMDevice.selection(in: [], preferring: nil) == nil)
        precondition(KVMDevice.selection(in: [], preferring: second) == nil)
        precondition(KVMDevice.selection(in: [first, second], preferring: nil) == first)
        precondition(KVMDevice.selection(in: [discovered, first], preferring: nil) == discovered)
        precondition(KVMDevice.selection(in: [first, second], preferring: second) == second)
        precondition(KVMDevice.selection(in: [discovered, renamed], preferring: second)?.name == renamed.name)
        precondition(KVMDevice.selection(in: [first, discovered], preferring: second) == discovered)
        precondition(KVMDevice.selection(in: [first, otherPort], preferring: second) == first)
        precondition(KVMDevice.selection(in: [first], preferring: second) == first)
        precondition(KVMAddress("KVM.local", port: "")?.host == "kvm.local")
        precondition(KVMAddress("https://kvm.local:8443/", port: "443")?.port == 8443)
        precondition(KVMAddress("192.0.2.1", port: "443")?.port == 443)
        precondition(KVMAddress("[::1]:8443", port: "443")?.port == 8443)
        for value in ["", "host:0", "host:99999", "host:not-a-port", "https://name:password@host", "host/path"] {
            precondition(KVMAddress(value, port: "443") == nil)
        }
        let suite = "Overlook.DeviceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let credentials = TestCredentials()
        let freshAudio = ConnectionAudioPreferences()
        precondition(!freshAudio.playback && !freshAudio.microphone && freshAudio.volume == 1)
        precondition(ConnectionAudioPreferences.load(for: second, from: defaults) == freshAudio)
        let rememberedAudio = ConnectionAudioPreferences(playback: true, microphone: true, volume: 0.37)
        rememberedAudio.save(for: second, in: defaults)
        let sameAddress = device("another-id", second.host.uppercased())
        precondition(ConnectionAudioPreferences.load(for: sameAddress, from: UserDefaults(suiteName: suite)!) == rememberedAudio)
        precondition(ConnectionAudioPreferences.load(for: otherPort, from: defaults) == freshAudio)
        precondition(ConnectionAudioPreferences.load(for: first, from: defaults) == freshAudio)
        // The Settings toggle and the next connection must see the same value.
        var settings = ConnectionAudioSettings(defaults: defaults)
        settings.update(for: nil, microphone: true)
        precondition(settings.preferences(for: nil).microphone && settings.preferences(for: first).microphone)
        settings.select(first)
        precondition(!settings.hasPendingChanges && settings.preferences(for: first).microphone)
        settings.update(for: first, microphone: false)
        precondition(!settings.preferences(for: first).microphone)
        settings.select(first) // connect after explicitly disabling the microphone
        precondition(!settings.preferences(for: first).microphone)
        precondition(!ConnectionAudioPreferences.load(for: first, from: defaults).microphone)

        // A per-device edit can arrive before SwiftUI reports its selection change.
        settings.update(for: nil, microphone: true, volume: 0.6)
        settings.update(for: first, microphone: false)
        settings.select(first)
        let savedAudio = ConnectionAudioPreferences.load(for: first, from: defaults)
        precondition(!savedAudio.microphone && savedAudio.volume == 0.6)
        precondition(settings.preferences(for: second) == rememberedAudio)
        settings.update(for: nil, microphone: false)
        settings.select(second) // direct menu-bar connection
        precondition(settings.preferences(for: second) == .init(playback: true, microphone: false, volume: 0.37))
        precondition(ConnectionAudioPreferences.load(for: second, from: defaults) == settings.preferences(for: second))
        settings.update(for: nil, playback: false)
        settings.update(for: second, playback: true)
        settings.select(second)
        precondition(settings.preferences(for: second).playback && !settings.hasPendingChanges)

        let silent = ConnectionAudioPreferences(playback: false, microphone: false, volume: 0)
        silent.save(for: second, in: defaults)
        precondition(ConnectionAudioPreferences.load(for: renamed, from: defaults) == silent)
        defaults.set(Data("invalid".utf8), forKey: first.audioPreferenceKey)
        precondition(ConnectionAudioPreferences.load(for: first, from: defaults) == freshAudio)
        let manager = KVMDeviceManager(deviceDefaults: defaults, credentials: credentials)
        manager.connectedDevice = first
        manager.availableDevices = [first, discovered]
        let saved = manager.saveManualDevice(host: second.host, port: 443)
        precondition(saved.name == discovered.name)
        precondition(manager.connectedDevice == first)
        precondition(manager.glkvmClient == nil)
        manager.setPasteKeymap("de", for: saved)
        let duplicate = manager.saveManualDevice(host: second.host.uppercased(), port: 443)
        precondition(duplicate.id == saved.id && duplicate.pasteKeymap == "de")
        let alternate = manager.saveManualDevice(host: second.host, port: 8443)
        precondition(alternate.id != saved.id)
        let loaded = KVMDeviceManager(deviceDefaults: defaults, credentials: credentials)
        precondition(loaded.availableDevices.count == 2 && loaded.availableDevices.contains(saved))
        precondition(loaded.connectedDevice == nil)
        manager.connectedDevice = duplicate
        let named = manager.renameDevice(discovered, to: "  Office 💻  ")
        precondition(named.displayName == "Office 💻" && named.name == discovered.name)
        precondition(named.id == saved.id && named.pasteKeymap == "de")
        precondition(manager.connectedDevice?.displayName == named.displayName)
        precondition(manager.connectedDevice?.id == saved.id && manager.glkvmClient == nil)
        precondition(manager.availableDevices.first { $0.id == alternate.id }?.customName == nil)
        let manual = manager.addManualDevice(host: second.host.uppercased(), port: 443, type: .glinetComet)
        precondition(manual.id == saved.id && manual.displayName == named.displayName)
        let again = manager.saveManualDevice(host: second.host, port: 443, customName: "   ")
        precondition(again.displayName == named.displayName)
        manager.setPasteKeymap("fr", for: again)
        let another = manager.saveManualDevice(host: second.host, port: 8443, customName: " Lab\nKVM ")
        precondition(another.displayName == "Lab KVM" && another.id == alternate.id)
        precondition(manager.connectedDevice?.displayName == named.displayName)
        let reopened = KVMDeviceManager(deviceDefaults: defaults, credentials: credentials)
        precondition(reopened.availableDevices.count == 2)
        precondition(reopened.availableDevices.first { $0.id == saved.id }?.customName == named.customName)
        precondition(reopened.availableDevices.first { $0.id == saved.id }?.pasteKeymap == "fr")
        let hyphenated = reopened.renameDevice(named, to: "demo-pc")
        precondition(reopened.renameDevice(named, to: "demo-pc").id == saved.id)
        let confirmed = KVMDeviceManager(deviceDefaults: defaults, credentials: credentials)
        precondition(confirmed.availableDevices.count == 2)
        precondition(confirmed.availableDevices.first { $0.id == hyphenated.id }?.displayName == "demo-pc")
        let cleared = reopened.renameDevice(named, to: "\n  ")
        precondition(cleared.displayName == discovered.name && cleared.customName == nil)
        precondition(KVMDeviceManager(deviceDefaults: defaults, credentials: credentials).availableDevices.first { $0.id == saved.id }?.customName == nil)

        // A pre-alias record can still hold a token awaiting Keychain migration. A rename is local metadata only.
        let legacy = #"[{"host":"legacy.example","port":443,"name":"Original","type":"glinet_comet","authToken":"test-only","capabilities":[],"pasteKeymap":"de"}]"#
        let key = "overlook.saved_devices.v1"
        defaults.set(Data(legacy.utf8), forKey: key)
        let legacyManager = KVMDeviceManager(deviceDefaults: defaults, credentials: credentials)
        let old = legacyManager.availableDevices[0]
        precondition(old.customName == nil && old.displayName == "Original")
        let renamedLegacy = legacyManager.saveManualDevice(host: old.host, port: old.port, customName: "Main PC")
        precondition(renamedLegacy.id == old.id && renamedLegacy.displayName == "Main PC")
        let restored = KVMDeviceManager(deviceDefaults: defaults, credentials: credentials).availableDevices[0]
        precondition(restored.authToken == "test-only" && restored.pasteKeymap == "de" && restored.host == old.host)
        precondition(KVMError.authenticationFailed.passwordPromptMessage(for: restored, prefilled: false).contains("Main PC (legacy.example:443)"))
        await checkAutomaticConnections()
        print("Device selection, renaming, audio preferences and automatic connections passed.")
    }

    @MainActor private static func checkAutomaticConnections() async {
        let credentials = TestCredentials()
        let suite = "Overlook.StartupTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func launch() -> KVMDeviceManager { KVMDeviceManager(deviceDefaults: defaults, credentials: credentials) }

        let empty = launch()
        precondition(empty.takeStartupDevice() == nil)
        let desk = empty.saveManualDevice(host: "desk.invalid", port: 443, customName: "demo-pc")
        precondition(empty.takeStartupDevice() == nil)
        let single = launch()
        precondition(single.takeStartupDevice()?.displayName == "demo-pc")
        precondition(single.takeStartupDevice() == nil)

        let lab = single.saveManualDevice(host: desk.host, port: 8443, customName: "lab")
        single.connectedDevice = desk
        single.setAutomaticConnection(to: lab)
        precondition(single.connectedDevice?.id == desk.id)
        precondition(!single.automaticallyConnects(to: desk) && single.automaticallyConnects(to: lab))
        let next = launch()
        precondition(next.takeStartupDevice()?.port == 8443)
        next.disconnectFromDevice()
        precondition(next.takeStartupDevice() == nil)
        next.setAutomaticConnection(to: nil)
        precondition(launch().takeStartupDevice() == nil)
        precondition(RemoteKeyboardShortcuts.save(nil, for: .paste, connection: lab.connectionString, in: defaults) == nil)
        precondition(RemoteKeyboardShortcuts.load(for: lab.connectionString, from: defaults)[.paste] == nil)
        let pins = "overlook.certificate_pins.v1"
        defaults.set(["desk.invalid:443": "desk", "desk.invalid:8443": "lab"], forKey: pins)
        await next.forgetDevice(lab).value
        let firstDeletes = await credentials.deleted
        precondition(firstDeletes == ["auth-token desk.invalid:8443", "password desk.invalid:8443"])
        precondition(defaults.dictionary(forKey: pins) as? [String: String] == ["desk.invalid:443": "desk"])
        precondition(RemoteKeyboardShortcuts.load(for: lab.connectionString, from: defaults)[.paste] == RemoteKeyboardAction.paste.defaultShortcut)
        precondition(launch().takeStartupDevice() == nil)

        // Migrate an existing installation with one saved KVM, including after a rename.
        defaults.removeObject(forKey: "overlook.connectOnLaunch.v1")
        let migrated = launch()
        _ = migrated.renameDevice(desk, to: "studio-pc")
        precondition(migrated.automaticallyConnects(to: desk))
        precondition(launch().takeStartupDevice()?.displayName == "studio-pc")
        // More than one pre-existing device requires a choice.
        let other = migrated.saveManualDevice(host: "other.invalid", port: 443)
        defaults.removeObject(forKey: "overlook.connectOnLaunch.v1")
        let multiple = launch()
        precondition(multiple.takeStartupDevice() == nil)
        multiple.setAutomaticConnection(to: other)

        // A manual connection can start from the menu bar before the first window appears.
        let manual = launch()
        precondition(manual.beginConnectionAttempt())
        precondition(!manual.beginConnectionAttempt() && manual.takeStartupDevice() == nil)
        manual.endConnectionAttempt()
        precondition(manual.beginConnectionAttempt())
        manual.endConnectionAttempt()
        await manual.forgetDevice(other).value
        let allDeletes = await credentials.deleted
        precondition(allDeletes == firstDeletes + ["auth-token other.invalid:443", "password other.invalid:443"])
        precondition(!manual.automaticallyConnects(to: desk))
        precondition(launch().takeStartupDevice() == nil)

        var discovered = other
        discovered.id = "discovered-again"
        manual.availableDevices.append(discovered)
        precondition(launch().takeStartupDevice() == nil)
        manual.setAutomaticConnection(to: discovered)
        let savedDiscovery = launch().takeStartupDevice()
        precondition(savedDiscovery?.id.hasPrefix("saved-") == true && savedDiscovery?.host == discovered.host)
        let busy = launch()
        busy.connectedDevice = desk
        precondition(busy.takeStartupDevice() == nil)
        busy.disconnectFromDevice()
        precondition(busy.takeStartupDevice() == nil)
    }
}

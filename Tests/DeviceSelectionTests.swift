import Foundation

@main
struct DeviceSelectionTests {
    @MainActor static func main() {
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
        let freshAudio = ConnectionAudioPreferences()
        precondition(!freshAudio.playback && !freshAudio.microphone && freshAudio.volume == 1)
        precondition(ConnectionAudioPreferences.load(for: second, from: defaults) == freshAudio)
        let rememberedAudio = ConnectionAudioPreferences(playback: true, microphone: true, volume: 0.37)
        rememberedAudio.save(for: second, in: defaults)
        let sameAddress = device("another-id", second.host.uppercased())
        precondition(ConnectionAudioPreferences.load(for: sameAddress, from: UserDefaults(suiteName: suite)!) == rememberedAudio)
        precondition(ConnectionAudioPreferences.load(for: otherPort, from: defaults) == freshAudio)
        precondition(ConnectionAudioPreferences.load(for: first, from: defaults) == freshAudio)
        let silent = ConnectionAudioPreferences(playback: false, microphone: false, volume: 0)
        silent.save(for: second, in: defaults)
        precondition(ConnectionAudioPreferences.load(for: renamed, from: defaults) == silent)
        defaults.set(Data("invalid".utf8), forKey: first.audioPreferenceKey)
        precondition(ConnectionAudioPreferences.load(for: first, from: defaults) == freshAudio)
        let manager = KVMDeviceManager(deviceDefaults: defaults)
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
        let loaded = KVMDeviceManager(deviceDefaults: defaults)
        precondition(loaded.availableDevices.count == 2 && loaded.availableDevices.contains(saved))
        precondition(loaded.connectedDevice == nil)
        print("Selection, save while connected, duplicate handling, and relaunch passed.")
    }
}

import Foundation

@main
struct DeviceSelectionTests {
    static func main() {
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
        print("Device selection tests passed")
    }
}

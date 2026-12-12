import Foundation

// Every request stays in this process. No device, saved session or user files are used.
final class MediaFixture: URLProtocol {
    static var requests: [URLRequest] = []
    static var files = ["Guide.pdf": 12, "Debian.iso": 806_451_200, "Notes + café.txt": 4]
    static var usb = false
    static var cd = false
    static var selected = ""
    static var busy = false
    static var reject = false
    static var incomplete = false
    static var disconnectAfterRead: (() -> Void)?
    static var free = 4_100_000_000
    static var ready = true
    static var volume = "demo"

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        if url.host == "files.invalid" {
            precondition(request.value(forHTTPHeaderField: "Cookie") == nil)
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/octet-stream"])!
            client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client!.urlProtocol(self, didLoad: Data("demo".utf8))
            client!.urlProtocolDidFinishLoading(self)
            return
        }
        precondition(url.host == "drive.invalid")
        Self.requests.append(request)
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let q = Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.value ?? "") })
        var result: [String: Any] = [:]
        var raw: Data?
        if url.path == "/api/msd" {
            precondition(request.cachePolicy == .reloadIgnoringLocalCacheData && request.httpMethod == "GET")
            let images = Self.files.mapValues { ["size": $0, "complete": true, "removable": true] as [String: Any] }
            result = [
                "online": Self.ready, "enabled": true, "busy": Self.busy,
                "drive_partition": ["connected": Self.usb],
                "drive": ["connected": Self.cd, "image": ["name": Self.selected], "cdrom": true],
                "storage": ["parts": ["": ["size": 6_152_380_000, "free": Self.free]], "images": images],
                "available_devices": ["media": ["uuid": Self.volume, "is_current": true, "label": "GLKVM"]]
            ]
            Self.disconnectAfterRead?()
            Self.disconnectAfterRead = nil
        } else if url.path == "/api/msd/read" {
            precondition(request.httpMethod == "GET")
            precondition(q["image"] == "Notes + café.txt" && url.absoluteString.contains("%2B"))
            raw = Data((Self.incomplete ? "ab" : "abcd").utf8)
        } else {
            precondition(request.httpMethod == "POST")
            if !Self.reject {
                switch url.path {
                case "/api/msd/partition_connect":
                    precondition(q == ["path": "/dev/block/by-name/media"])
                    Self.usb = true
                case "/api/msd/partition_disconnect":
                    precondition(q.isEmpty)
                    Self.usb = false
                case "/api/msd/set_params":
                    precondition(q == ["image":"Debian.iso", "cdrom":"true", "rw":"false"])
                    Self.selected = q["image"]!
                case "/api/msd/set_connected":
                    Self.cd = q["connected"] == "true"
                case "/api/msd/remove":
                    Self.files.removeValue(forKey: q["image"]!)
                case "/api/msd/write":
                    precondition(q["prefix"] == "" && q["remove_incomplete"] == "1")
                    precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/octet-stream")
                    let name = q["image"]!
                    Self.files[name] = 4
                    result = ["image": ["name": name, "size": 4, "written": Self.incomplete ? 2 : 4]]
                default: preconditionFailure("Unexpected command \(url.path)")
                }
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let data = raw ?? (try! JSONSerialization.data(withJSONObject: ["ok": !Self.reject || url.path == "/api/msd", "result": result]))
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: data)
        client!.urlProtocolDidFinishLoading(self)
    }

    static func makeClient() throws -> GLKVMClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MediaFixture.self]
        return try GLKVMClient(host: "drive.invalid", allowInsecureTLS: false, configuration: config)
    }
}

@main struct VirtualMediaTests {
    @MainActor static func main() async throws {
        let client = try MediaFixture.makeClient()
        var current = true
        let library = MediaLibrary(target: "Simulated KVM", client: client, isCurrent: { current })
        func writes() -> [String] {
            MediaFixture.requests.filter { $0.httpMethod == "POST" }.map { $0.url!.path }
        }
        @MainActor func wait(_ expectedSuccess: Bool = true, line: UInt = #line) async throws {
            while library.working { try await Task.sleep(for: .milliseconds(5)) }
            precondition((library.error == nil) == expectedSuccess, "line \(line) · \(library.error ?? "no error")")
        }
        library.refresh()
        try await wait()
        let first = library.snapshot!
        precondition(first.canMountUSB && first.files.count == 3 && first.capacity == 6_152_380_000)
        let iso = first.files.first(where: \.isImage)!
        let notes = first.files.first { $0.name.hasPrefix("Notes") }!
        precondition(!MediaAction.mountDisc(notes).allowed(on: first))
        for bad in ["..", "", "/tmp/abc", "../abc", "dir/file", "file\\bad", "one:two", "bad\nname"] {
            precondition(!MediaFile.validName(bad))
        }
        library.perform(.mountUSB)
        library.perform(.mountUSB)
        try await wait()
        precondition(writes() == ["/api/msd/partition_connect"] && library.snapshot?.usb == true)
        library.perform(.remove(notes))
        library.perform(.mountDisc(iso))
        precondition(!library.working && !library.canManage)
        library.perform(.ejectUSB)
        try await wait()
        library.perform(.mountDisc(iso))
        try await wait()
        precondition(library.snapshot?.disc == true && !library.canManage)
        library.perform(.ejectDisc)
        try await wait()
        precondition(writes().suffix(3) == ["/api/msd/set_params", "/api/msd/set_connected", "/api/msd/set_connected"])
        let count = writes().count
        MediaFixture.busy = true
        library.perform(.remove(notes))
        try await wait(false)
        precondition(writes().count == count)
        MediaFixture.busy = false
        library.refresh()
        try await wait()
        MediaFixture.volume = "other"
        library.perform(.mountUSB)
        try await wait(false)
        precondition(writes().count == count)
        library.refresh()
        try await wait()
        MediaFixture.reject = true
        library.perform(.mountUSB)
        try await wait(false)
        precondition(writes().count == count + 1 && !MediaFixture.usb)
        MediaFixture.reject = false
        library.refresh()
        try await wait()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let local = root.appendingPathComponent("A + B.txt")
        try Data("abcd".utf8).write(to: local)
        library.upload([local])
        try await wait()
        let uploaded = library.snapshot!.files.first { $0.name == local.lastPathComponent }!
        let uploadCount = writes().count
        library.upload([local])
        try await wait(false)
        precondition(writes().count == uploadCount)
        library.refresh()
        try await wait()
        library.perform(.remove(uploaded))
        try await wait()
        precondition(!library.snapshot!.files.contains(uploaded))
        MediaFixture.free = 2
        library.upload([local])
        try await wait(false)
        precondition(writes().count == uploadCount + 1)
        MediaFixture.free = 100
        library.refresh()
        try await wait()
        MediaFixture.incomplete = true
        library.upload([local])
        try await wait(false)
        library.refresh()
        try await wait()
        let destination = root.appendingPathComponent(notes.name)
        library.download(notes, to: root)
        try await wait(false)
        precondition(!fm.fileExists(atPath: destination.path))
        MediaFixture.incomplete = false
        library.refresh()
        try await wait()
        library.download(notes, to: root)
        try await wait()
        let data = try Data(contentsOf: destination)
        precondition(data == Data("abcd".utf8))
        library.download(notes, to: root)
        try await wait(false)
        library.refresh()
        try await wait()
        for input in ["http://files.invalid/demo", "file:///tmp/foo", "https://user@files.invalid/file", "no-url"] {
            precondition(MediaLibrary.directLink(input) == nil)
        }
        let link = MediaLibrary.directLink("https://files.invalid/demo")!
        let linkConfig = URLSessionConfiguration.ephemeral
        linkConfig.protocolClasses = [MediaFixture.self]
        client.authToken = "fictional-test-value"
        library.importLink(link, name: "Link.txt", configuration: linkConfig)
        try await wait()
        precondition(library.snapshot!.files.contains(where: { $0.name == "Link.txt" && $0.size == 4 }))
        let previousCount = writes().count
        library.upload([local])
        library.cancel()
        try await wait()
        precondition(writes().count == previousCount)
        library.refresh()
        try await wait()
        MediaFixture.disconnectAfterRead = { current = false }
        library.perform(.remove(notes))
        try await wait()
        precondition(writes().count == previousCount)
        print("Virtual Media passed · USB, ISO, eject, duplicate prevention, stale state, cancellation, rejection, transfer sizes, filenames, download and delete")
    }
}

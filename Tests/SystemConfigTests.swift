import Foundation

/// Keeps one settings object and replaces it with each POST body, as the device does.
private final class SimulatedSettingsStore: URLProtocol {
    static var stored = Data("{}".utf8)
    static var requests: [String] = []
    static var failReads = false

    static func store(_ json: String) { stored = Data(json.utf8) }

    /// Sorted keys, with `true` and `1` kept apart, so stored objects compare as text.
    static func canonical(_ data: Data) -> String {
        let object = try! JSONSerialization.jsonObject(with: data)
        return String(decoding: try! JSONSerialization.data(withJSONObject: object, options: .sortedKeys), as: UTF8.self)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        precondition(url.host == "board.invalid")
        Self.requests.append("\(request.httpMethod!) \(url.path)")
        var status = 200
        switch (request.httpMethod!, url.path) {
        case ("GET", "/api/system/get_config"):
            if Self.failReads { status = 502 }
        case ("POST", "/api/system/set_config"):
            precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let stream = request.httpBodyStream!
            stream.open()
            var body = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                body.append(buffer, count: count)
            }
            stream.close()
            precondition(try! JSONSerialization.jsonObject(with: body) is [String: Any])
            Self.stored = body
        default:
            preconditionFailure("Unexpected request \(Self.requests.last!)")
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        var json = Data(#"{"ok":true,"result":{"success":true,"config":"#.utf8)
        json.append(Self.stored)
        json.append(Data("}}".utf8))
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: status == 200 ? json : Data(#"{"ok":false,"result":{}}"#.utf8))
        client!.urlProtocolDidFinishLoading(self)
    }
}

@main
struct SystemConfigTests {
    @MainActor static func main() async throws {
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [SimulatedSettingsStore.self]
        let client = try GLKVMClient(host: "board.invalid", allowInsecureTLS: false, configuration: session)
        let read = "GET /api/system/get_config", write = "POST /api/system/set_config"

        // The web console stores settings Overlook has no field for (language, swap_cmd_ctrl,
        // port_names), a value Overlook cannot read (relative_sense) and no Fingerbot strength.
        SimulatedSettingsStore.store(#"{"language":"de","swap_cmd_ctrl":true,"port_names":{"1":"NAS","2":"Router"},"stream_quality":3,"show_cursor":false,"relative_sense":1.5,"mouse_jiggle":false}"#)
        let loaded = try await client.getSystemConfig()
        precondition(loaded.streamQuality == 3 && !loaded.showCursor && !loaded.mouseJiggle)
        precondition(loaded.relativeSense == 10 && loaded.fingerbotStrength == 0 && loaded.videoMode.isEmpty)

        // Without a change there is nothing to save.
        SimulatedSettingsStore.requests = []
        let untouched = SimulatedSettingsStore.stored
        let unchanged = try await client.setSystemConfig(loaded, changedFrom: loaded)
        precondition(unchanged == loaded)
        precondition(SimulatedSettingsStore.requests.isEmpty && SimulatedSettingsStore.stored == untouched)

        // One switch changes one key. The console changed another setting after Overlook loaded
        // its copy, and that change stays too.
        SimulatedSettingsStore.store(#"{"language":"de","swap_cmd_ctrl":true,"port_names":{"1":"NAS","2":"Router"},"stream_quality":3,"show_cursor":true,"relative_sense":1.5,"mouse_jiggle":false}"#)
        var edited = loaded
        edited.mouseJiggle = true
        let saved = try await client.setSystemConfig(edited, changedFrom: loaded)
        precondition(SimulatedSettingsStore.requests == [read, write])
        precondition(SimulatedSettingsStore.canonical(SimulatedSettingsStore.stored) ==
            #"{"language":"de","mouse_jiggle":true,"port_names":{"1":"NAS","2":"Router"},"relative_sense":1.5,"show_cursor":true,"stream_quality":3,"swap_cmd_ctrl":true}"#)
        precondition(saved.mouseJiggle && saved.showCursor && saved.streamQuality == 3)

        // A device that never stored settings receives the changed keys and no defaults.
        SimulatedSettingsStore.store("{}")
        var quality = saved
        quality.streamQuality = 2
        quality.showCursor = false
        _ = try await client.setSystemConfig(quality, changedFrom: saved)
        precondition(SimulatedSettingsStore.canonical(SimulatedSettingsStore.stored) == #"{"show_cursor":false,"stream_quality":2}"#)

        // If the stored settings cannot be read, nothing is written over them.
        SimulatedSettingsStore.failReads = true
        SimulatedSettingsStore.requests = []
        let before = SimulatedSettingsStore.stored
        do {
            _ = try await client.setSystemConfig(saved, changedFrom: quality)
            fatalError("Saved without reading the stored settings")
        } catch GLKVMClient.ClientError.httpError(statusCode: 502, body: _) {}
        precondition(SimulatedSettingsStore.requests == [read] && SimulatedSettingsStore.stored == before)

        // A change made on the page while a save was under way is put on top of the device's
        // reply, so its own save sends that change and not an old value of a setting the
        // console changed in the meantime.
        var sent = loaded
        sent.mouseJiggle = true
        var page = sent
        page.streamQuality = 1
        var reply = sent
        reply.showCursor = true
        let shown = try reply.applying(page.changes(from: sent))
        precondition(shown.streamQuality == 1 && shown.showCursor && shown.mouseJiggle)
        let waiting = try shown.changes(from: reply)
        precondition(waiting == ["stream_quality": .int(1)])
        let nothingNewer = try reply.applying(sent.changes(from: sent))
        precondition(nothingNewer == reply)
        print("Settings saves changed only the edited keys and kept console-only, newer and unreadable values.")
    }
}

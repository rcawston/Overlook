import Combine
import Foundation
#if canImport(WebRTC)
import WebRTC
#endif

/// Hold real URLSession requests in memory until the test releases or cancels them.
private final class DelayedKVM: URLProtocol, @unchecked Sendable {
    static let requests = AsyncStream.makeStream(of: DelayedKVM.self)
    private let stopped = AsyncStream.makeStream(of: Void.self)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        precondition(request.url?.host == "session.invalid")
        Self.requests.continuation.yield(self)
    }

    override func stopLoading() {
        stopped.continuation.yield(())
        stopped.continuation.finish()
    }

    /// URLSession can call stopLoading on successful requests too. Wait only
    /// on the specific outstanding request to which we have never replied.
    func waitUntilStopped() async {
        var signals = stopped.stream.makeAsyncIterator()
        let signal: Void? = await signals.next()
        precondition(signal != nil)
    }

    func reply() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: Data(#"{"ok":true,"result":{}}"#.utf8))
        client!.urlProtocolDidFinishLoading(self)
    }
}

@main
struct SessionSafetyTests {
    @MainActor static func main() async throws {
        let timeout = Task {
            try await Task.sleep(for: .seconds(15))
            fatalError("Timed out waiting for a simulated KVM request or cancellation")
        }
        defer { timeout.cancel() }
        let suite = "Overlook.SessionSafety.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        checkStreamStatistics()
#if canImport(WebRTC)
        try await checkMicrophone(defaults: defaults)
#endif
        let manager = KVMDeviceManager(deviceDefaults: defaults, credentials: TestCredentials())
        let device = manager.saveManualDevice(host: "session.invalid", port: 443)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DelayedKVM.self]
        let client = try GLKVMClient(host: device.host, allowInsecureTLS: false, configuration: config)
        let replacement = try GLKVMClient(host: device.host, allowInsecureTLS: false, configuration: config)
        var requests = DelayedKVM.requests.stream.makeAsyncIterator()

        // The window and menu bar share this handoff from HID to WebRTC.
        enum Completion: CaseIterable { case disconnect, replaceClient, replaceDevice, replaceAttempt, connected }
        for scenario in Completion.allCases {
            let attempt = manager.beginConnectionAttempt()!
            manager.connectedDevice = device
            manager.glkvmClient = client
            var starts = 0
            let connection = Task { @MainActor in
                defer { manager.endConnectionAttempt(attempt) }
                try await manager.finishConnection(to: device, attempt: attempt, prepareInput: {
                    precondition($0 === client)
                }) { starts += 1 }
            }
            let hid = await requests.next()!
            precondition(hid.request.url?.path == "/api/hid/set_connected")
            precondition(hid.request.url?.query == "connected=true")
            switch scenario {
            case .disconnect: manager.disconnectFromDevice()
            case .replaceClient: manager.glkvmClient = replacement
            case .replaceDevice: manager.connectedDevice = manager.saveManualDevice(host: device.host, port: 8443)
            case .replaceAttempt:
                manager.disconnectFromDevice()
                precondition(manager.beginConnectionAttempt() != nil)
                manager.connectedDevice = device
                manager.glkvmClient = client
            case .connected: break
            }
            hid.reply()
            try await connection.value
            precondition(starts == (scenario == .connected ? 1 : 0))
            precondition(manager.isStartingConnection == (scenario == .replaceAttempt))
            manager.disconnectFromDevice()
        }

        // Exercise the HTTP request itself, without the system clipboard or an event tap.
        let input = InputManager()
        // Cancellation before clipboard access must also prevent the read itself.
        input.startPaste(client: client, keymap: "en-us", releases: nil,
                         readText: { preconditionFailure("Read after cancel") }, stillActive: { true })
        input.cancelPaste()
        func paste(_ length: Int) {
            input.startPaste(client: client, keymap: "en-us", releases: nil,
                             readText: { String(repeating: "x", count: length) }, stillActive: { true })
        }
        paste(1100)
        let first = await requests.next()!
        precondition(first.request.url?.path == "/api/hid/print")
        precondition(input.pasteProgress == .init(typedCharacters: 0, totalCharacters: 1100))
        first.reply()
        let second = await requests.next()!
        precondition(input.pasteProgress == .init(typedCharacters: 500, totalCharacters: 1100))
        input.cancelPaste()
        precondition(!input.isPasteInProgress && input.pasteProgress == nil)
        paste(75) // An old cancellation must not clear the new task.
        await second.waitUntilStopped()
        let next = await requests.next()!
        precondition(input.pasteProgress == .init(typedCharacters: 0, totalCharacters: 75))
        input.setViewOnly(true)
        await next.waitUntilStopped()
        paste(30)
        precondition(!input.isPasteInProgress && input.pasteProgress == nil && input.pasteErrorMessage == nil)
        input.setViewOnly(false)
        paste(501)
        let beforeReconnect = await requests.next()!
        input.releaseHeldInput(preservingPaste: true)
        beforeReconnect.reply()
        let afterReconnect = await requests.next()!
        precondition(input.pasteProgress == .init(typedCharacters: 500, totalCharacters: 501))
        afterReconnect.reply()
        while input.isPasteInProgress { await Task.yield() }
        precondition(input.pasteProgress == nil && input.pasteErrorMessage == nil)
        print("Late HID replies, replacement sessions, active paste cancellation, View Only and video reconnect passed.")
    }

    /// A repeated sample must not announce a change, or every observing view redraws each second.
    @MainActor private static func checkStreamStatistics() {
        let statistics = StreamStatistics()
        var changes = 0
        let observation = statistics.objectWillChange.sink { changes += 1 }
        defer { observation.cancel() }

        precondition(!statistics.isObserved)
        statistics.beginObserving()
        statistics.beginObserving()
        statistics.endObserving()
        precondition(statistics.isObserved)
        statistics.endObserving()
        statistics.endObserving()
        precondition(!statistics.isObserved && changes == 0)

        let video = StreamStatistics.Video(kbps: 900, jitterMs: 2)
        for _ in 0..<3 {
            statistics.setVideo(video)
            statistics.setAudio(.init())
            statistics.setLatency(0)
        }
        precondition(changes == 1 && statistics.video == video)
        statistics.setLatency(12)
        statistics.setAudio(.init(kbps: 64))
        precondition(changes == 3)
        statistics.reset()
        precondition(changes == 6 && statistics.latency == 0)
        precondition(statistics.video == .init() && statistics.audio == .init())
        statistics.reset()
        precondition(changes == 6)
        print("Stream statistics published only changed samples.")
    }

#if canImport(WebRTC)
    /// Use the real connection path but stop before opening a signaling socket.
    @MainActor private static func checkMicrophone(defaults: UserDefaults) async throws {
        let device = KVMDevice(id: "saved-fixture", name: "Fixture", host: "[", port: 443,
                               type: .glinetComet, authToken: "", capabilities: [])
        precondition(URL(string: device.webRTCURL) == nil)
        RTCInitializeSSL()
        let rtc = WebRTCManager(audioDefaults: defaults, requestMicrophoneAccess: {
            preconditionFailure("Unexpected microphone request")
        })
        for withSelection in [true, false] {
            rtc.disconnect(endingSession: true)
            await rtc.setAudio(microphone: true, enabled: true)
            precondition(rtc.audioPreferences(for: nil).microphone)
            if withSelection { rtc.selectAudioDevice(device) }
            precondition(rtc.audioPreferences(for: device).microphone)
            await rtc.setAudio(microphone: true, enabled: false, for: device)
            precondition(!rtc.audioPreferences(for: device).microphone)
            let before = ConnectionAudioPreferences.load(for: device, from: defaults)
            precondition(!before.microphone)
            do {
                try await rtc.connect(to: device)
                preconditionFailure("Invalid fixture URL unexpectedly connected")
            } catch WebRTCError.invalidSignalingURL { }
            let saved = ConnectionAudioPreferences.load(for: device, from: defaults)
            precondition(!rtc.micEnabled && !rtc.audioPreferences(for: device).microphone && before == saved)
        }
        print("WebRTC connection preserved the explicit microphone choice with and without a selection callback.")
    }
#endif
}

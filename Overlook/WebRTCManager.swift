import Foundation
#if canImport(CoreVideo)
import CoreVideo
#endif
#if canImport(CoreAudio)
import CoreAudio
#endif
#if canImport(WebRTC)
@preconcurrency import WebRTC
#endif
#if canImport(AVFoundation)
import AVFoundation
#endif
import Network
import Combine

struct InputEvent: Codable {
    let type: String
    let data: [String: JSONValue]
    
    enum CodingKeys: String, CodingKey {
        case type
        case data
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try container.encode(data, forKey: .data)
    }
    
    init(type: String, data: [String: JSONValue]) {
        self.type = type
        self.data = data
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        data = try container.decode([String: JSONValue].self, forKey: .data)
    }
}

#if canImport(WebRTC)
@MainActor
class WebRTCManager: NSObject, ObservableObject {
    @Published var videoView: RTCMTLNSVideoView?
    @Published var isConnected = false
    @Published var latency: Int = 0
    // OCR reads this on demand. Publishing every sample redraws unrelated SwiftUI views.
    private(set) var currentFrame: CVPixelBuffer?
    @Published var videoSize: CGSize?
    @Published var inboundVideoKbps: Int?
    @Published var inboundFps: Double?
    @Published var inboundVideoPlayoutDelayMs: Int?
    @Published var inboundVideoJitterMs: Int?
    @Published var inboundVideoDecodeMs: Int?
    @Published var inboundVideoPacketsLost: Int?
    @Published var iceCurrentRoundTripTimeMs: Int?
    @Published var inboundAudioKbps: Int?
    @Published var inboundAudioPlayoutDelayMs: Int?
    @Published var inboundAudioJitterMs: Int?
    @Published var inboundAudioPacketsLost: Int?
    @Published var audioIceCurrentRoundTripTimeMs: Int?
    @Published private(set) var audioEnabled = false
    @Published private(set) var micEnabled = false
    @Published private(set) var updatingAudio = false
    @Published private(set) var audioNotice: String?
    @Published private var audioSettings: ConnectionAudioSettings
    private var preferredAudio: ConnectionAudioPreferences { audioPreferences(for: lastConnectedDevice) }
    var playbackVolume: Double {
        get { audioPreferences(for: lastConnectedDevice).volume }
        set { setPlaybackVolume(newValue, for: lastConnectedDevice) }
    }
    private let audioDefaults: UserDefaults
    private var streamGeneration = UUID()
    @Published var preferLowLatencyPlayout = true
    @Published var isConnecting = false
    @Published var hasEverConnectedToStream = false
    @Published var isStreamStalled = false
    /// The KVM is reachable but the remote computer sends no picture, e.g. its display is asleep.
    @Published var hasNoVideoSignal = false
    @Published private(set) var signalingLost = false
    @Published var lastDisconnectReason: String?
    @Published var lastVideoFrameAgeSeconds: Int?
    /// Set when the last connect attempt failed before any video arrived; shown in place of the video.
    @Published var connectFailureMessage: String?

    private var peerConnection: RTCPeerConnection?
    private var audioPeerConnection: RTCPeerConnection?
    private var videoTrack: RTCVideoTrack?
    private var localAudioTrack: RTCAudioTrack?
    private var localAudioSender: RTCRtpSender?
    private var dataChannel: RTCDataChannel?
    private var factory: RTCPeerConnectionFactory?
    private var customAudioDevice: WebRTCAudioDevice?
    private var connectionTimer: Timer?
    private var latencyMeasurementStart: Date?

    private var lastConnectedDevice: KVMDevice?

    private let audioDevicesListenerQueue = DispatchQueue(label: "com.overlook.audio-device-change")
    private var audioDevicesListenerBlock: AudioObjectPropertyListenerBlock?
    private var audioDeviceChangeDebounceTask: Task<Void, Never>?
    private var isAutoReconnectInProgress: Bool = false
    private var lastAutoReconnectAt: Date?

    private var lastInboundVideoBytesReceived: Int64?
    private var lastInboundVideoBytesTimestamp: TimeInterval?

    private var lastInboundAudioBytesReceived: Int64?
    private var lastInboundAudioBytesTimestamp: TimeInterval?

    private var lastJitterBufferDelaySeconds: Double?
    private var lastJitterBufferEmittedCount: Double?

    private var lastAudioJitterBufferDelaySeconds: Double?
    private var lastAudioJitterBufferEmittedCount: Double?

    private var lastPlayoutHintApplyTime: TimeInterval?

    private let audioInputDeviceUIDDefaultsKey = "overlook.audio.inputDeviceUID"
    private let audioOutputDeviceUIDDefaultsKey = "overlook.audio.outputDeviceUID"

    private var fpsWindowStartTime: CFTimeInterval = 0
    private var fpsFrameCount: Int = 0
    private var lastFpsPublishTime: CFTimeInterval = 0

    private let streamHealthQueue = DispatchQueue(label: "com.overlook.stream-health")
    private var lastVideoFrameTime: CFTimeInterval?
    private var connectedIceTime: CFTimeInterval?
    private var streamHealthTimer: Timer?

    private var streamHealth = StreamHealth()
    private var sourceCheckTask: Task<Void, Never>?

    /// Asks the KVM whether its video source is online; nil if it cannot tell.
    var readVideoSourceOnline: (@MainActor () async -> Bool?)?
    
    private var signalingSession: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?

    private var janusSessionId: Int?
    private var janusHandleId: Int?
    private var janusAudioHandleId: Int?
    private var janusKeepAliveTimer: Timer?
    private var janusWaiters: [String: CheckedContinuation<[String: Any], Error>] = [:]

    private var isFrameCaptureEnabled: Bool = false
    private var lastFrameCaptureTime: CFTimeInterval = 0
    
    private let requestMicrophoneAccess: () async -> Bool

    override convenience init() {
        self.init(requestMicrophoneAccess: Self.ensureMicrophoneAccess)
    }

    init(audioDefaults: UserDefaults = .standard, requestMicrophoneAccess: @escaping () async -> Bool) {
        self.audioDefaults = audioDefaults
        self.audioSettings = ConnectionAudioSettings(defaults: audioDefaults)
        self.requestMicrophoneAccess = requestMicrophoneAccess
        super.init()
        setupWebRTC()
        startAudioDeviceChangeMonitoring()
    }

    deinit {
        if let block = audioDevicesListenerBlock {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )

            _ = AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                audioDevicesListenerQueue,
                block
            )
        }

        audioDevicesListenerBlock = nil
        audioDeviceChangeDebounceTask?.cancel()
        audioDeviceChangeDebounceTask = nil
    }

    private func setLastVideoFrameTime(_ time: CFTimeInterval?) {
        streamHealthQueue.sync {
            lastVideoFrameTime = time
        }
    }

    private func getLastVideoFrameTime() -> CFTimeInterval? {
        streamHealthQueue.sync {
            lastVideoFrameTime
        }
    }
    
    private func setupWebRTC() {
        let inputUID = audioDefaults.string(forKey: audioInputDeviceUIDDefaultsKey) ?? ""
        let outputUID = audioDefaults.string(forKey: audioOutputDeviceUIDDefaultsKey) ?? ""
        let useCustomAudioDevice = !(inputUID.isEmpty && outputUID.isEmpty)

        let audioDevice: WebRTCAudioDevice? = useCustomAudioDevice
            ? WebRTCAudioDevice(inputDeviceUID: inputUID, outputDeviceUID: outputUID)
            : nil
        customAudioDevice = audioDevice

        factory = WebRTCFactoryBuilder.makeFactory(with: audioDevice)

        if videoView == nil {
            videoView = RTCMTLNSVideoView(frame: .zero)
        }
    }

    private func startAudioDeviceChangeMonitoring() {
        guard audioDevicesListenerBlock == nil else { return }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            Task { @MainActor in
                self.handleAudioDevicesChanged()
            }
        }

        audioDevicesListenerBlock = block
        _ = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            audioDevicesListenerQueue,
            block
        )
    }

    private func stopAudioDeviceChangeMonitoring() {
        guard let block = audioDevicesListenerBlock else { return }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        _ = AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            audioDevicesListenerQueue,
            block
        )

        audioDevicesListenerBlock = nil
        audioDeviceChangeDebounceTask?.cancel()
        audioDeviceChangeDebounceTask = nil
    }

    private func shouldAutoReconnectForMissingSelectedDevices() -> Bool {
        guard peerConnection != nil else { return false }

        let inputUID = audioDefaults.string(forKey: audioInputDeviceUIDDefaultsKey) ?? ""
        let outputUID = audioDefaults.string(forKey: audioOutputDeviceUIDDefaultsKey) ?? ""

        let selectedInputMissing = !inputUID.isEmpty && CoreAudioDevices.deviceID(forUID: inputUID) == nil
        let selectedOutputMissing = !outputUID.isEmpty && CoreAudioDevices.deviceID(forUID: outputUID) == nil

        let inputRelevant = micEnabled
        let outputRelevant = audioEnabled

        if selectedInputMissing && inputRelevant { return true }
        if selectedOutputMissing && outputRelevant { return true }
        return false
    }

    private func handleAudioDevicesChanged() {
        guard shouldAutoReconnectForMissingSelectedDevices() else { return }
        guard peerConnection != nil else { return }
        guard lastConnectedDevice != nil else { return }

        audioDeviceChangeDebounceTask?.cancel()
        audioDeviceChangeDebounceTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 800_000_000) } catch { return }
            self?.autoReconnectIfStillNeeded()
        }
    }

    private func autoReconnectIfStillNeeded() {
        guard isAutoReconnectInProgress == false else { return }
        guard let device = lastConnectedDevice else { return }
        guard shouldAutoReconnectForMissingSelectedDevices() else { return }

        let now = Date()
        if let last = lastAutoReconnectAt, now.timeIntervalSince(last) < 3.0 {
            return
        }
        lastAutoReconnectAt = now

        isAutoReconnectInProgress = true
        let generation = streamGeneration
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isAutoReconnectInProgress = false }
            guard self.streamGeneration == generation else { return }
            await self.reconnect(to: device)
        }
    }
    
    func connect(to device: KVMDevice) async throws {
        if peerConnection != nil || webSocketTask != nil { disconnect() }
        let generation = streamGeneration
        selectAudioDevice(device)
        lastConnectedDevice = device
        audioNotice = nil
        setupWebRTC()

        guard let factory = factory else {
            throw WebRTCError.factoryNotInitialized
        }

        isConnecting = true
        resetStreamHealth()
        lastDisconnectReason = nil
        lastVideoFrameAgeSeconds = nil
        connectFailureMessage = nil
        setLastVideoFrameTime(nil)
        connectedIceTime = nil
        hasEverConnectedToStream = false

        do {
            if videoView == nil {
                videoView = RTCMTLNSVideoView(frame: .zero)
            }
            
            // Create peer connection
            let configuration = RTCConfiguration()
            configuration.iceServers = [
                RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"])
            ]
            configuration.sdpSemantics = .unifiedPlan
            
            let constraints = RTCMediaConstraints(
                mandatoryConstraints: nil,
                optionalConstraints: ["OfferToReceiveVideo": "true"]
            )
            
            peerConnection = factory.peerConnection(
                with: configuration,
                constraints: constraints,
                delegate: self
            )

            // Setup data channel for input events
            setupDataChannel()
            
            // Connect to signaling server
            try await connectToSignalingServer(device: device)
            
            guard streamGeneration == generation else { throw CancellationError() }
            // Start connection quality monitoring
            startLatencyMonitoring()
            startStreamHealthMonitoring()
        } catch {
            guard streamGeneration == generation else { throw CancellationError() }
            let reason = "Connect failed: \(String(describing: error))"
            disconnect()
            lastDisconnectReason = reason
            connectFailureMessage = WebRTCError.connectFailureMessage(for: error)
            throw error
        }
    }

    func reconnect(to device: KVMDevice) async {
        disconnect()
        do {
            try await connect(to: device)
        } catch is CancellationError {
            return
        } catch {
            isConnecting = false
            lastDisconnectReason = "Reconnect failed: \(String(describing: error))"
        }
    }

    func setFrameCaptureEnabled(_ enabled: Bool) {
        isFrameCaptureEnabled = enabled

        if enabled == false {
            currentFrame = nil
        }
    }
    
    private func setupDataChannel() {
        guard let peerConnection = peerConnection else { return }
        
        let dataChannelConfig = RTCDataChannelConfiguration()
        dataChannelConfig.isOrdered = true
        dataChannelConfig.isNegotiated = false
        dataChannelConfig.channelId = 0
        
        dataChannel = peerConnection.dataChannel(
            forLabel: "input-events",
            configuration: dataChannelConfig
        )
        dataChannel?.delegate = self
    }

    func setPreferLowLatencyPlayout(_ enabled: Bool) {
        preferLowLatencyPlayout = enabled
        applyPlayoutDelayHintIfPossible()
    }

    private func applyPlayoutDelayHintIfPossible() {
        guard let peerConnection else { return }
        guard preferLowLatencyPlayout else { return }
        for receiver in peerConnection.receivers {
            guard let kind = receiver.track?.kind else { continue }
            guard kind == "video" || kind == "audio" else { continue }
            WebRTCFactoryBuilder.setPlayoutDelayHintIfSupportedFor(receiver, seconds: 0.0)
        }
    }
    
    private func connectToSignalingServer(device: KVMDevice) async throws {
        guard let rawURL = URL(string: device.webRTCURL) else {
            throw WebRTCError.invalidSignalingURL
        }

        let url = normalizedWebSocketURL(rawURL)
        print("WebRTC signaling connect: \(url.absoluteString)")

        let config = URLSessionConfiguration.default
        // Checks the device's certificate against its pin before the token cookie is sent.
        let trustDelegate = DeviceTLSDelegate(host: device.host, port: device.port)
        let session = URLSession(configuration: config, delegate: trustDelegate, delegateQueue: nil)
        signalingSession = session

        var request = URLRequest(url: url)
        if !device.authToken.isEmpty {
            request.setValue("auth_token=\(device.authToken)", forHTTPHeaderField: "Cookie")
        }
        request.setValue(device.originURL, forHTTPHeaderField: "Origin")
        request.setValue("janus-protocol", forHTTPHeaderField: "Sec-WebSocket-Protocol")

        let socket = session.webSocketTask(with: request)
        webSocketTask = socket
        socket.resume()
        Task { await listenForSignalingMessages(on: socket) }

        // Janus session setup
        let createTransaction = makeJanusTransaction()
        let createResponse: [String: Any]
        do {
            createResponse = try await requestJanus([
                "janus": "create",
                "transaction": createTransaction,
            ])

        } catch {
            if let mismatch = trustDelegate.mismatch {
                throw mismatch
            }
            // The first send fails if the WebSocket handshake was refused; report the HTTP status then.
            if let response = webSocketTask?.response as? HTTPURLResponse, response.statusCode != 101 {
                throw WebRTCError.signalingRejected(statusCode: response.statusCode)
            }
            throw error
        }
        guard socket === webSocketTask else { throw CancellationError() }
        guard let data = createResponse["data"] as? [String: Any],
              let sessionId = data["id"] as? Int else {
            throw WebRTCError.signalingConnectionLost
        }
        janusSessionId = sessionId

        let attachTransaction = makeJanusTransaction()
        let attachResponse = try await requestJanus([
            "janus": "attach",
            "plugin": "janus.plugin.ustreamer",
            "opaque_id": "oid-\(UUID().uuidString)",
            "transaction": attachTransaction,
            "session_id": sessionId,
        ])

        guard socket === webSocketTask else { throw CancellationError() }
        guard let attachData = attachResponse["data"] as? [String: Any],
              let handleId = attachData["id"] as? Int else {
            throw WebRTCError.signalingConnectionLost
        }
        janusHandleId = handleId

        // Video handle always requests video-only to avoid A/V sync causing video buffering.
        let watchTransaction = makeJanusTransaction()
        try await sendJanusMessage([
            "janus": "message",
            "body": [
                "request": "watch",
                "params": [
                    "orientation": 0,
                    "audio": false,
                    "video": true,
                    "mic": false,
                    "camera": false,
                ],
            ],
            "transaction": watchTransaction,
            "session_id": sessionId,
            "handle_id": handleId,
        ])

        guard socket === webSocketTask else { throw CancellationError() }
        if preferredAudio.playback || preferredAudio.microphone {
            updatingAudio = true
            defer { if socket === webSocketTask { updatingAudio = false } }
            do {
                try await configureAudio(for: device)
            } catch {
                guard socket === webSocketTask else { throw CancellationError() }
                audioFailed(error)
            }
        }
        guard socket === webSocketTask else { throw CancellationError() }
        startJanusKeepAlive()
    }

    private func isAudioTarget(_ device: KVMDevice) -> Bool {
        lastConnectedDevice?.matches(host: device.host, port: device.port) == true
    }

    func selectAudioDevice(_ device: KVMDevice?) {
        guard let device, audioSettings.hasPendingChanges else { return }
        audioSettings.select(device)
    }

    func audioPreferences(for device: KVMDevice?) -> ConnectionAudioPreferences {
        audioSettings.preferences(for: device)
    }

    func setPlaybackVolume(_ value: Double, for device: KVMDevice?) {
        guard value.isFinite else { return }
        audioSettings.update(for: device, volume: value)
        guard let device, isAudioTarget(device) else { return }
        let preferences = audioPreferences(for: device)
        for receiver in audioPeerConnection?.receivers ?? [] {
            (receiver.track as? RTCAudioTrack)?.source.volume = preferences.volume
        }
    }

    func setAudio(microphone: Bool, enabled: Bool, for target: KVMDevice? = nil) async {
        let device = target ?? lastConnectedDevice
        let current = device.map(isAudioTarget) ?? false
        guard !current || !updatingAudio else { return }
        if microphone {
            audioSettings.update(for: device, microphone: enabled)
        } else {
            audioSettings.update(for: device, playback: enabled)
        }
        guard current, let device else { return }
        let generation = streamGeneration
        updatingAudio = true
        defer { if generation == streamGeneration { updatingAudio = false } }
        audioNotice = nil
        if microphone && !enabled {
            localAudioTrack?.isEnabled = false
            micEnabled = false
        } else if !microphone && !enabled {
            audioEnabled = false
            for receiver in audioPeerConnection?.receivers ?? [] {
                receiver.track?.isEnabled = false
            }
        }
        guard janusSessionId != nil, janusHandleId != nil, !isConnecting else { return }
        do {
            try await configureAudio(for: device)
        } catch {
            if generation == streamGeneration { audioFailed(error) }
        }
    }

    private func audioFailed(_ error: Error) {
        clearAudioPeer()
        audioEnabled = false
        micEnabled = false
        audioNotice = "Audio could not start. \(error.localizedDescription)"
    }

    private func clearAudioPeer() {
        localAudioTrack?.isEnabled = false
        localAudioSender = nil
        localAudioTrack = nil
        audioPeerConnection?.close()
        audioPeerConnection = nil
    }

    private func configureAudio(for device: KVMDevice) async throws {
        guard let session = janusSessionId, let video = peerConnection, let factory else { return }
        let previousHandle = janusAudioHandleId
        janusAudioHandleId = nil
        clearAudioPeer()
        micEnabled = false
        audioEnabled = false
        if let previousHandle {
            try await sendJanusMessage(["janus": "detach", "transaction": makeJanusTransaction(),
                                        "session_id": session, "handle_id": previousHandle])
        }
        guard peerConnection === video, janusSessionId == session else { throw CancellationError() }
        if preferredAudio.microphone {
            let granted = await requestMicrophoneAccess()
            guard peerConnection === video, janusSessionId == session else { throw CancellationError() }
            if !granted {
                audioSettings.update(for: device, microphone: false)
                audioNotice = "Allow Overlook in System Settings → Privacy & Security → Microphone to share your microphone."
            }
        }
        audioEnabled = preferredAudio.playback
        micEnabled = preferredAudio.microphone
        guard audioEnabled || micEnabled else { return }

        let constraints = RTCMediaConstraints(mandatoryConstraints: nil,
                optionalConstraints: ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": "false"])
        guard let audio = factory.peerConnection(with: video.configuration, constraints: constraints, delegate: self)
        else { throw WebRTCError.factoryNotInitialized }
        audioPeerConnection = audio
        if micEnabled { setupLocalMicrophoneTrackIfNeeded(factory: factory, peerConnection: audio) }

        let response = try await requestJanus(["janus": "attach", "plugin": "janus.plugin.ustreamer",
            "transaction": makeJanusTransaction(), "session_id": session])
        guard peerConnection === video, audioPeerConnection === audio else { throw CancellationError() }
        guard let data = response["data"] as? [String: Any], let handle = data["id"] as? Int else {
            throw WebRTCError.signalingConnectionLost
        }
        janusAudioHandleId = handle
        try await sendJanusMessage([
            "janus": "message", "transaction": makeJanusTransaction(), "session_id": session, "handle_id": handle,
            "body": ["request": "watch", "params": ["orientation": 0, "audio": audioEnabled, "video": false,
                                                      "mic": micEnabled, "camera": false]]
        ])
    }

    private func startJanusKeepAlive() {
        janusKeepAliveTimer?.invalidate()
        janusKeepAliveTimer = Timer.scheduledTimer(withTimeInterval: 25.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                do {
                    try await self.sendJanusKeepAlive()
                } catch {
                    // Ignore keepalive errors, next user action will reconnect
                }
            }
        }
    }

    private func sendJanusKeepAlive() async throws {
        guard let sessionId = janusSessionId else { return }
        try await sendJanusMessage([
            "janus": "keepalive",
            "session_id": sessionId,
            "transaction": makeJanusTransaction(),
        ])
    }

    private func sendJanusTrickleCandidate(_ candidate: RTCIceCandidate, handleId: Int) async throws {
        guard let sessionId = janusSessionId else {
            return
        }

        try await sendJanusMessage([
            "janus": "trickle",
            "candidate": [
                "candidate": candidate.sdp,
                "sdpMid": candidate.sdpMid ?? "0",
                "sdpMLineIndex": Int(candidate.sdpMLineIndex),
            ],
            "transaction": makeJanusTransaction(),
            "session_id": sessionId,
            "handle_id": handleId,
        ])
    }

    private func sendJanusTrickleCompleted(handleId: Int) async throws {
        guard let sessionId = janusSessionId else {
            return
        }

        try await sendJanusMessage([
            "janus": "trickle",
            "candidate": ["completed": true],
            "transaction": makeJanusTransaction(),
            "session_id": sessionId,
            "handle_id": handleId,
        ])
    }

    private func makeJanusTransaction() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    // Register the reply before sending. A fast local KVM can answer during the send.
    private func requestJanus(_ message: [String: Any]) async throws -> [String: Any] {
        guard let socket = webSocketTask, let id = message["transaction"] as? String,
              let data = try? JSONSerialization.data(withJSONObject: message),
              let text = String(data: data, encoding: .utf8) else { throw WebRTCError.signalingConnectionLost }
        let timeout = Task { @MainActor in
            try await Task.sleep(for: .seconds(10))
            janusWaiters.removeValue(forKey: id)?.resume(throwing: URLError(.timedOut))
        }
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            janusWaiters[id] = continuation
            Task {
                do { try await socket.send(.string(text)) }
                catch { janusWaiters.removeValue(forKey: id)?.resume(throwing: error) }
            }
        }
    }

    private func sendJanusMessage(_ message: [String: Any]) async throws {
        guard let webSocketTask = webSocketTask,
              let data = try? JSONSerialization.data(withJSONObject: message),
              let text = String(data: data, encoding: .utf8) else {
            throw WebRTCError.signalingConnectionLost
        }
        try await webSocketTask.send(.string(text))
    }

    private func normalizedWebSocketURL(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }

        if comps.scheme == "https" {
            comps.scheme = "wss"
        } else if comps.scheme == "http" {
            comps.scheme = "ws"
        } else if comps.scheme == nil {
            comps.scheme = "wss"
        }

        return comps.url ?? url
    }
    
    private func listenForSignalingMessages(on socket: URLSessionWebSocketTask) async {
        while socket === webSocketTask {
            do {
                let message = try await socket.receive()
                guard socket === webSocketTask else { return }
                await handleSignalingMessage(message)
            } catch {
                guard socket === webSocketTask else { return }
                signalingLost = true
                let pending = janusWaiters
                janusWaiters.removeAll()
                for waiter in pending.values { waiter.resume(throwing: error) }
                print("WebSocket receive error: \(error)")
                isConnecting = false
                if isConnected || hasEverConnectedToStream || lastDisconnectReason == nil {
                    lastDisconnectReason = "Signaling connection lost"
                }
                break
            }
        }
    }
    
    private func handleSignalingMessage(_ message: URLSessionWebSocketTask.Message) async {
        switch message {
        case .string(let string):
            guard let data = string.data(using: .utf8),
                  let signalingMessage = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return
            }

            await handleJanusMessage(signalingMessage)
            
        case .data(let data):
            guard let signalingMessage = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return
            }

            await handleJanusMessage(signalingMessage)
            
        @unknown default:
            break
        }
    }

    private func handleJanusMessage(_ message: [String: Any]) async {
        if let transaction = message["transaction"] as? String,
           let waiter = janusWaiters.removeValue(forKey: transaction) {
            waiter.resume(returning: message)
            return
        }

        guard let janusType = message["janus"] as? String else { return }
        if let sender = message["sender"] as? Int, sender != janusHandleId && sender != janusAudioHandleId { return }
        if let sender = message["sender"] as? Int, sender == janusAudioHandleId {
            let plugin = (message["plugindata"] as? [String: Any])?["data"] as? [String: Any]
            if janusType == "error" || plugin?["error"] != nil {
                audioFailed(WebRTCError.signalingConnectionLost)
                return
            }
        }
        if janusType == "trickle" {
            guard let candidateObj = message["candidate"] as? [String: Any],
                  let candidateString = candidateObj["candidate"] as? String,
                  let videoPeerConnection = peerConnection else {
                return
            }

            let senderHandleId = message["sender"] as? Int
            let peerConnection: RTCPeerConnection
            if let senderHandleId, senderHandleId == janusAudioHandleId, let audioPeerConnection {
                peerConnection = audioPeerConnection
            } else {
                peerConnection = videoPeerConnection
            }

            if (candidateObj["completed"] as? Bool) == true {
                return
            }

            let sdpMid = candidateObj["sdpMid"] as? String
            let sdpMLineIndex: Int32
            if let idx32 = candidateObj["sdpMLineIndex"] as? Int32 {
                sdpMLineIndex = idx32
            } else if let idx = candidateObj["sdpMLineIndex"] as? Int {
                sdpMLineIndex = Int32(idx)
            } else {
                sdpMLineIndex = 0
            }
            let iceCandidate = RTCIceCandidate(sdp: candidateString, sdpMLineIndex: sdpMLineIndex, sdpMid: sdpMid)
            try? await peerConnection.add(iceCandidate)
            return
        }

        if janusType != "event" { return }

        let senderHandleId = message["sender"] as? Int
        guard let jsep = message["jsep"] as? [String: Any],
              let jsepType = jsep["type"] as? String,
              jsepType == "offer",
              let sdpString = jsep["sdp"] as? String else {
            return
        }

        await handleOfferSDP(sdpString, senderHandleId: senderHandleId)
    }
    
    private func handleOfferSDP(_ sdpString: String, senderHandleId: Int?) async {
        guard let videoHandleId = janusHandleId else { return }

        let peerConnection: RTCPeerConnection?
        let handleId: Int?
        if let senderHandleId, senderHandleId == janusAudioHandleId {
            peerConnection = audioPeerConnection
            handleId = janusAudioHandleId
        } else {
            peerConnection = self.peerConnection
            handleId = videoHandleId
        }

        guard let peerConnection, let handleId else { return }
        
        let sessionDescription = RTCSessionDescription(
            type: .offer,
            sdp: sdpString
        )
        
        do {
            try await peerConnection.setRemoteDescription(sessionDescription)
        } catch {
            print("Failed to set remote description: \(error)")
        }
        
        // Create and send answer
        await createAndSendAnswer(peerConnection: peerConnection, handleId: handleId)
    }

    private func createAndSendAnswer(peerConnection: RTCPeerConnection, handleId: Int) async {

        do {
            let sessionDescription = try await peerConnection.answer(
                for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
            )
            try await peerConnection.setLocalDescription(sessionDescription)
        } catch {
            print("Failed to create/send answer: \(error)")
            return
        }
        
        // Send answer to Janus
        guard peerConnection === self.peerConnection || peerConnection === self.audioPeerConnection,
              let localDescription = peerConnection.localDescription,
              let sessionId = janusSessionId else {
            return
        }

        let startTransaction = makeJanusTransaction()
        do {
            try await sendJanusMessage([
                "janus": "message",
                "body": ["request": "start"],
                "transaction": startTransaction,
                "session_id": sessionId,
                "handle_id": handleId,
                "jsep": [
                    "type": "answer",
                    "sdp": localDescription.sdp,
                ],
            ])
        } catch {
            print("Failed to send Janus answer: \(error)")
        }
    }
    
    private func startLatencyMonitoring() {
        connectionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task {
                await self.measureLatency()
                await self.measureStreamStats()
            }
        }
    }

    private func startStreamHealthMonitoring() {
        streamHealthTimer?.invalidate()
        streamHealthTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                let now = CACurrentMediaTime()

                if self.isConnected == false {
                    self.resetStreamHealth()
                    self.lastVideoFrameAgeSeconds = nil
                    return
                }

                let lastFrame = self.getLastVideoFrameTime()
                let age = lastFrame.map { now - $0 }

                let ageSeconds = age.map { max(0, Int($0.rounded())) }
                if self.lastVideoFrameAgeSeconds != ageSeconds {
                    self.lastVideoFrameAgeSeconds = ageSeconds
                }

                self.streamHealth.update(now: now, lastFrame: lastFrame, connectedAt: self.connectedIceTime)
                self.publishStreamHealth()
                // A late answer about this interruption must not count towards the next one.
                if self.streamHealth.state == .flowing { self.cancelSourceCheck() }
                if self.streamHealth.shouldCheckSource(now: now) { self.checkVideoSource() }
            }
        }
    }

    private func checkVideoSource() {
        guard sourceCheckTask == nil, let read = readVideoSourceOnline else { return }
        let generation = streamGeneration
        sourceCheckTask = Task { @MainActor [weak self] in
            let online = await read()
            guard !Task.isCancelled, let self, self.streamGeneration == generation else { return }
            self.sourceCheckTask = nil
            let now = CACurrentMediaTime()
            self.streamHealth.sourceAnswered(online: online, now: now)
            self.streamHealth.update(now: now, lastFrame: self.getLastVideoFrameTime(), connectedAt: self.connectedIceTime)
            self.publishStreamHealth()
        }
    }

    private func publishStreamHealth() {
        let stalled = streamHealth.state == .stalled
        let noSignal = streamHealth.state == .noSignal
        if hasNoVideoSignal != noSignal {
            hasNoVideoSignal = noSignal
            NSLog("[Overlook video] remote video signal %@", noSignal ? "is off" : "check ended")
        }
        guard isStreamStalled != stalled else { return }
        isStreamStalled = stalled
        lastDisconnectReason = stalled ? "Video stream stalled" : nil
    }

    private func cancelSourceCheck() {
        sourceCheckTask?.cancel()
        sourceCheckTask = nil
    }

    private func resetStreamHealth() {
        cancelSourceCheck()
        streamHealth = StreamHealth()
        if isStreamStalled { isStreamStalled = false }
        if hasNoVideoSignal { hasNoVideoSignal = false }
    }

    private func measureStreamStats() async {
        guard let peerConnection else {
            await MainActor.run {
                inboundVideoKbps = nil
                inboundVideoPlayoutDelayMs = nil
                inboundVideoJitterMs = nil
                inboundVideoDecodeMs = nil
                inboundVideoPacketsLost = nil
                iceCurrentRoundTripTimeMs = nil
                inboundAudioKbps = nil
                inboundAudioPlayoutDelayMs = nil
                inboundAudioJitterMs = nil
                inboundAudioPacketsLost = nil
                audioIceCurrentRoundTripTimeMs = nil
            }
            return
        }

        if preferLowLatencyPlayout {
            let now = Date().timeIntervalSince1970
            if lastPlayoutHintApplyTime == nil || (now - (lastPlayoutHintApplyTime ?? 0)) > 2.0 {
                applyPlayoutDelayHintIfPossible()
                lastPlayoutHintApplyTime = now
            }
        }

        let lastBytes = lastInboundVideoBytesReceived
        let lastTs = lastInboundVideoBytesTimestamp

        let report = await peerConnection.statistics()
        func numberValue(_ any: Any?) -> NSNumber? {
            any as? NSNumber
        }

        var bytesReceived: Int64?
        var jitterSeconds: Double?
        var jitterBufferDelaySeconds: Double?
        var jitterBufferEmittedCount: Double?
        var totalDecodeTimeSeconds: Double?
        var framesDecoded: Double?
        var packetsLost: Int?

        var currentRoundTripTimeSeconds: Double?

        for statistic in report.statistics.values {
            if statistic.type == "candidate-pair" {
                let selected = (statistic.values["selected"] as? Bool)
                    ?? (numberValue(statistic.values["selected"])?.boolValue)
                    ?? false
                guard selected else { continue }

                if let rtt = numberValue(statistic.values["currentRoundTripTime"])?.doubleValue {
                    currentRoundTripTimeSeconds = rtt
                }
                continue
            }

            guard statistic.type == "inbound-rtp" else { continue }

            if let kind = statistic.values["kind"] as? String, kind != "video" { continue }
            if let mediaType = statistic.values["mediaType"] as? String, mediaType != "video" { continue }

            if let n = numberValue(statistic.values["bytesReceived"]) {
                bytesReceived = n.int64Value
            }
            if let n = numberValue(statistic.values["jitter"]) {
                jitterSeconds = n.doubleValue
            }
            if let n = numberValue(statistic.values["jitterBufferDelay"]) {
                jitterBufferDelaySeconds = n.doubleValue
            }
            if let n = numberValue(statistic.values["jitterBufferEmittedCount"]) {
                jitterBufferEmittedCount = n.doubleValue
            }
            if let n = numberValue(statistic.values["totalDecodeTime"]) {
                totalDecodeTimeSeconds = n.doubleValue
            }
            if let n = numberValue(statistic.values["framesDecoded"]) {
                framesDecoded = n.doubleValue
            }
            if let n = numberValue(statistic.values["packetsLost"]) {
                packetsLost = n.intValue
            }

            break
        }

        let now = Date().timeIntervalSince1970

        guard let bytesReceived else {
            await MainActor.run {
                self.lastInboundVideoBytesReceived = nil
                self.lastInboundVideoBytesTimestamp = nil
                self.inboundVideoKbps = nil
                self.inboundVideoPlayoutDelayMs = nil
                self.inboundVideoJitterMs = nil
                self.inboundVideoDecodeMs = nil
                self.inboundVideoPacketsLost = nil
                self.iceCurrentRoundTripTimeMs = nil
            }
            return
        }

        var kbps: Int?
        if let lastBytes, let lastTs {
            let dt = now - lastTs
            let db = Double(bytesReceived - lastBytes)
            if dt > 0, db >= 0 {
                kbps = Int((db * 8.0 / dt) / 1000.0)
            }
        }

        let jitterMs: Int?
        if let jitterSeconds {
            jitterMs = Int((jitterSeconds * 1000.0).rounded())
        } else {
            jitterMs = nil
        }

        let playoutDelayMs: Int? = {
            guard let jitterBufferDelaySeconds,
                  let jitterBufferEmittedCount,
                  jitterBufferEmittedCount > 0 else {
                return nil
            }

            if let lastDelay = lastJitterBufferDelaySeconds,
               let lastEmitted = lastJitterBufferEmittedCount {
                let dDelay = jitterBufferDelaySeconds - lastDelay
                let dEmit = jitterBufferEmittedCount - lastEmitted
                if dDelay >= 0, dEmit > 0 {
                    return Int(((dDelay / dEmit) * 1000.0).rounded())
                }
            }

            return Int(((jitterBufferDelaySeconds / jitterBufferEmittedCount) * 1000.0).rounded())
        }()

        let decodeMs: Int?
        if let totalDecodeTimeSeconds,
           let framesDecoded,
           framesDecoded > 0 {
            decodeMs = Int(((totalDecodeTimeSeconds / framesDecoded) * 1000.0).rounded())
        } else {
            decodeMs = nil
        }

        let rttMs: Int?
        if let currentRoundTripTimeSeconds {
            rttMs = Int((currentRoundTripTimeSeconds * 1000.0).rounded())
        } else {
            rttMs = nil
        }

        await MainActor.run {
            self.lastInboundVideoBytesReceived = bytesReceived
            self.lastInboundVideoBytesTimestamp = now
            self.lastJitterBufferDelaySeconds = jitterBufferDelaySeconds
            self.lastJitterBufferEmittedCount = jitterBufferEmittedCount
            self.inboundVideoKbps = kbps
            self.inboundVideoPlayoutDelayMs = playoutDelayMs
            self.inboundVideoJitterMs = jitterMs
            self.inboundVideoDecodeMs = decodeMs
            self.inboundVideoPacketsLost = packetsLost
            self.iceCurrentRoundTripTimeMs = rttMs
        }

        guard let audioPeerConnection else {
            await MainActor.run {
                self.lastInboundAudioBytesReceived = nil
                self.lastInboundAudioBytesTimestamp = nil
                self.lastAudioJitterBufferDelaySeconds = nil
                self.lastAudioJitterBufferEmittedCount = nil
                self.inboundAudioKbps = nil
                self.inboundAudioPlayoutDelayMs = nil
                self.inboundAudioJitterMs = nil
                self.inboundAudioPacketsLost = nil
                self.audioIceCurrentRoundTripTimeMs = nil
            }
            return
        }

        let lastAudioBytes = lastInboundAudioBytesReceived
        let lastAudioTs = lastInboundAudioBytesTimestamp

        let audioReport = await audioPeerConnection.statistics()
        func audioNumberValue(_ any: Any?) -> NSNumber? {
            any as? NSNumber
        }

        var audioBytesReceived: Int64?
        var audioJitterSeconds: Double?
        var audioJitterBufferDelaySeconds: Double?
        var audioJitterBufferEmittedCount: Double?
        var audioPacketsLost: Int?
        var audioCurrentRoundTripTimeSeconds: Double?

        for statistic in audioReport.statistics.values {
            if statistic.type == "candidate-pair" {
                let selected = (statistic.values["selected"] as? Bool)
                    ?? (audioNumberValue(statistic.values["selected"])?.boolValue)
                    ?? false
                guard selected else { continue }

                if let rtt = audioNumberValue(statistic.values["currentRoundTripTime"])?.doubleValue {
                    audioCurrentRoundTripTimeSeconds = rtt
                }
                continue
            }

            guard statistic.type == "inbound-rtp" else { continue }

            if let kind = statistic.values["kind"] as? String, kind != "audio" { continue }
            if let mediaType = statistic.values["mediaType"] as? String, mediaType != "audio" { continue }

            if let n = audioNumberValue(statistic.values["bytesReceived"]) {
                audioBytesReceived = n.int64Value
            }
            if let n = audioNumberValue(statistic.values["jitter"]) {
                audioJitterSeconds = n.doubleValue
            }
            if let n = audioNumberValue(statistic.values["jitterBufferDelay"]) {
                audioJitterBufferDelaySeconds = n.doubleValue
            }
            if let n = audioNumberValue(statistic.values["jitterBufferEmittedCount"]) {
                audioJitterBufferEmittedCount = n.doubleValue
            }
            if let n = audioNumberValue(statistic.values["packetsLost"]) {
                audioPacketsLost = n.intValue
            }

            break
        }

        let audioNow = Date().timeIntervalSince1970

        guard let audioBytesReceived else {
            await MainActor.run {
                self.lastInboundAudioBytesReceived = nil
                self.lastInboundAudioBytesTimestamp = nil
                self.lastAudioJitterBufferDelaySeconds = nil
                self.lastAudioJitterBufferEmittedCount = nil
                self.inboundAudioKbps = nil
                self.inboundAudioPlayoutDelayMs = nil
                self.inboundAudioJitterMs = nil
                self.inboundAudioPacketsLost = nil
                self.audioIceCurrentRoundTripTimeMs = nil
            }
            return
        }

        var audioKbps: Int?
        if let lastAudioBytes, let lastAudioTs {
            let dt = audioNow - lastAudioTs
            let db = Double(audioBytesReceived - lastAudioBytes)
            if dt > 0, db >= 0 {
                audioKbps = Int((db * 8.0 / dt) / 1000.0)
            }
        }

        let audioJitterMs: Int?
        if let audioJitterSeconds {
            audioJitterMs = Int((audioJitterSeconds * 1000.0).rounded())
        } else {
            audioJitterMs = nil
        }

        let audioPlayoutDelayMs: Int? = {
            guard let audioJitterBufferDelaySeconds,
                  let audioJitterBufferEmittedCount,
                  audioJitterBufferEmittedCount > 0 else {
                return nil
            }

            if let lastDelay = lastAudioJitterBufferDelaySeconds,
               let lastEmitted = lastAudioJitterBufferEmittedCount {
                let dDelay = audioJitterBufferDelaySeconds - lastDelay
                let dEmit = audioJitterBufferEmittedCount - lastEmitted
                if dDelay >= 0, dEmit > 0 {
                    return Int(((dDelay / dEmit) * 1000.0).rounded())
                }
            }

            return Int(((audioJitterBufferDelaySeconds / audioJitterBufferEmittedCount) * 1000.0).rounded())
        }()

        let audioRttMs: Int?
        if let audioCurrentRoundTripTimeSeconds {
            audioRttMs = Int((audioCurrentRoundTripTimeSeconds * 1000.0).rounded())
        } else {
            audioRttMs = nil
        }

        await MainActor.run {
            self.lastInboundAudioBytesReceived = audioBytesReceived
            self.lastInboundAudioBytesTimestamp = audioNow
            self.lastAudioJitterBufferDelaySeconds = audioJitterBufferDelaySeconds
            self.lastAudioJitterBufferEmittedCount = audioJitterBufferEmittedCount
            self.inboundAudioKbps = audioKbps
            self.inboundAudioPlayoutDelayMs = audioPlayoutDelayMs
            self.inboundAudioJitterMs = audioJitterMs
            self.inboundAudioPacketsLost = audioPacketsLost
            self.audioIceCurrentRoundTripTimeMs = audioRttMs
        }
    }
    
    private func measureLatency() async {
        latencyMeasurementStart = Date()
        
        // Send ping message through data channel
        let pingMessage: [String: Any] = ["type": "ping", "timestamp": Date().timeIntervalSince1970]
        
        guard let data = try? JSONSerialization.data(withJSONObject: pingMessage) else {
            return
        }
        
        let buffer = RTCDataBuffer(data: data, isBinary: true)
        dataChannel?.sendData(buffer)
    }
    
    func sendInputEvent(_ event: InputEvent) {
        guard let data = try? JSONEncoder().encode(event),
              let dataChannel = dataChannel,
              dataChannel.readyState == .open else {
            return
        }
        
        let buffer = RTCDataBuffer(data: data, isBinary: true)
        dataChannel.sendData(buffer)
    }
    
    func disconnect(endingSession: Bool = false) {
        audioEnabled = false
        micEnabled = false
        audioNotice = nil
        if endingSession {
            audioDeviceChangeDebounceTask?.cancel()
            audioDeviceChangeDebounceTask = nil
            lastConnectedDevice = nil
            audioSettings = ConnectionAudioSettings(defaults: audioDefaults)
        }
        signalingLost = false
        streamGeneration = UUID()
        updatingAudio = false
        connectionTimer?.invalidate()
        connectionTimer = nil

        streamHealthTimer?.invalidate()
        streamHealthTimer = nil

        janusKeepAliveTimer?.invalidate()
        janusKeepAliveTimer = nil
        janusSessionId = nil
        janusHandleId = nil
        janusAudioHandleId = nil
        let waiters = janusWaiters
        janusWaiters.removeAll()
        for (_, waiter) in waiters {
            waiter.resume(throwing: WebRTCError.signalingConnectionLost)
        }
        
        webSocketTask?.cancel()
        webSocketTask = nil
        
        dataChannel?.close()
        dataChannel = nil
        
        peerConnection?.close()
        peerConnection = nil

        clearAudioPeer()
        
        videoView = nil
        isConnected = false
        isConnecting = false
        hasEverConnectedToStream = false
        resetStreamHealth()
        lastDisconnectReason = nil
        lastVideoFrameAgeSeconds = nil
        connectFailureMessage = nil
        setLastVideoFrameTime(nil)
        connectedIceTime = nil
        latency = 0
        videoSize = nil
        setFrameCaptureEnabled(false)
        inboundVideoKbps = nil
        inboundFps = nil
        inboundVideoPlayoutDelayMs = nil
        inboundVideoJitterMs = nil
        inboundVideoDecodeMs = nil
        inboundVideoPacketsLost = nil
        iceCurrentRoundTripTimeMs = nil
        inboundAudioKbps = nil
        inboundAudioPlayoutDelayMs = nil
        inboundAudioJitterMs = nil
        inboundAudioPacketsLost = nil
        audioIceCurrentRoundTripTimeMs = nil
        lastInboundVideoBytesReceived = nil
        lastInboundVideoBytesTimestamp = nil
        lastInboundAudioBytesReceived = nil
        lastInboundAudioBytesTimestamp = nil
        lastAudioJitterBufferDelaySeconds = nil
        lastAudioJitterBufferEmittedCount = nil
        fpsWindowStartTime = 0
        fpsFrameCount = 0
        lastFpsPublishTime = 0
    }

    private static func ensureMicrophoneAccess() async -> Bool {
#if canImport(AVFoundation)
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
#else
        return false
#endif
    }

    private func setupLocalMicrophoneTrackIfNeeded(factory: RTCPeerConnectionFactory, peerConnection: RTCPeerConnection?) {
        guard localAudioTrack == nil else { return }
        guard let peerConnection else { return }

        let audioSource = factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
        let audioTrack = factory.audioTrack(with: audioSource, trackId: "audio0")
        localAudioTrack = audioTrack
        localAudioSender = peerConnection.add(audioTrack, streamIds: ["stream0"])
    }
}

// MARK: - RTCPeerConnectionDelegate
extension WebRTCManager: @preconcurrency RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {
        Task { @MainActor in
            print("Signaling state changed: \(stateChanged)")
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        Task { @MainActor in
            print("Media stream added")
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {
        Task { @MainActor in
            print("Media stream removed")
        }
    }
    
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {
        Task { @MainActor in
            print("Should negotiate")
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCIceConnectionState) {
        Task { @MainActor in
            // Drive UI connection state from the video peer connection only.
            // Audio may connect/disconnect independently when split into a separate PeerConnection.
            guard peerConnection === self.peerConnection else {
                print("(audio) ICE connection state changed: \(stateChanged)")
                return
            }

            isConnected = (stateChanged == .connected || stateChanged == .completed)
            if isConnected {
                isConnecting = false
                hasEverConnectedToStream = true
                connectedIceTime = CACurrentMediaTime()
                lastDisconnectReason = nil
            } else {
                if stateChanged == .disconnected {
                    lastDisconnectReason = "Video connection lost"
                    isConnecting = false
                } else if stateChanged == .failed {
                    lastDisconnectReason = "Video connection failed"
                    isConnecting = false
                } else if stateChanged == .closed {
                    lastDisconnectReason = "Video connection closed"
                    isConnecting = false
                }
            }
            print("ICE connection state changed: \(stateChanged)")
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCIceGatheringState) {
        Task { @MainActor in
            print("ICE gathering state changed: \(stateChanged)")

            guard peerConnection === self.peerConnection || peerConnection === self.audioPeerConnection else { return }
            if stateChanged == .complete {
                do {
                    if peerConnection === self.audioPeerConnection {
                        if let handleId = self.janusAudioHandleId {
                            try await sendJanusTrickleCompleted(handleId: handleId)
                        }
                    } else {
                        if let handleId = self.janusHandleId {
                            try await sendJanusTrickleCompleted(handleId: handleId)
                        }
                    }
                } catch {
                    // ignore
                }
            }
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        Task { @MainActor in
            do {
                guard peerConnection === self.peerConnection || peerConnection === self.audioPeerConnection else { return }
                if peerConnection === self.audioPeerConnection {
                    if let handleId = self.janusAudioHandleId {
                        try await sendJanusTrickleCandidate(candidate, handleId: handleId)
                    }
                } else {
                    if let handleId = self.janusHandleId {
                        try await sendJanusTrickleCandidate(candidate, handleId: handleId)
                    }
                }
            } catch {
                print("Failed to send Janus ICE candidate: \(error)")
            }
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {
        Task { @MainActor in
            print("ICE candidates removed")
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        Task { @MainActor in
            print("Data channel opened")
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams: [RTCMediaStream]) {
        if peerConnection === audioPeerConnection, let track = rtpReceiver.track as? RTCAudioTrack {
            track.isEnabled = audioEnabled
            track.source.volume = playbackVolume
            return
        }
        guard peerConnection === self.peerConnection else { return }
        applyPlayoutDelayHintIfPossible()
        guard let track = rtpReceiver.track as? RTCVideoTrack else { return }
        videoTrack = track
        if let videoView {
            track.add(videoView)
        }
        track.add(self)
    }
}

// MARK: - RTCDataChannelDelegate
extension WebRTCManager: @preconcurrency RTCDataChannelDelegate {
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        Task { @MainActor in
            print("Data channel state changed: \(dataChannel.readyState)")
        }
    }
    
    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard buffer.isBinary,
              let message = try? JSONDecoder().decode(InputMessage.self, from: buffer.data) else {
            return
        }
        
        Task { @MainActor in
            await handleDataChannelMessage(message)
        }
    }
    
    private func handleDataChannelMessage(_ message: InputMessage) async {
        switch message.type {
        case "pong":
            if let startTime = latencyMeasurementStart {
                latency = Int(Date().timeIntervalSince(startTime) * 1000)
                latencyMeasurementStart = nil
            }
        case "video-frame":
            // Handle video frame metadata if needed
            break
        default:
            break
        }
    }
 }

// MARK: - RTCVideoRenderer
extension WebRTCManager: @preconcurrency RTCVideoRenderer {
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }

        let now = CACurrentMediaTime()

        setLastVideoFrameTime(now)

        if fpsWindowStartTime == 0 {
            fpsWindowStartTime = now
            lastFpsPublishTime = now
        }

        fpsFrameCount += 1

        if now - lastFpsPublishTime >= 0.5 {
            let dt = now - fpsWindowStartTime
            if dt > 0 {
                // Both the title and the statistics panel display whole frames per second.
                let fps = (Double(fpsFrameCount) / dt).rounded()
                Task { @MainActor in
                    if inboundFps != fps { inboundFps = fps }
                }
            }
            fpsWindowStartTime = now
            fpsFrameCount = 0
            lastFpsPublishTime = now
        }

        guard isFrameCaptureEnabled else { return }

        let minInterval: CFTimeInterval = 1.0 / 12.0
        if now - lastFrameCaptureTime < minInterval {
            return
        }
        lastFrameCaptureTime = now

        if let cvBuffer = frame.buffer as? RTCCVPixelBuffer {
            let pb = cvBuffer.pixelBuffer
            Task { @MainActor in
                guard isFrameCaptureEnabled else { return }
                currentFrame = pb
            }
        }
    }
    
    func setSize(_ size: CGSize) {
        Task { @MainActor in
            if size.width > 0, size.height > 0 {
                videoSize = size
            }
        }
    }
}

// MARK: - Supporting Types
enum WebRTCError: Error {
    case factoryNotInitialized
    case invalidSignalingURL
    case signalingConnectionLost
    case signalingRejected(statusCode: Int)
    case peerConnectionFailed

    /// Text for the main window and the menu bar alert when the video connection could not be set up.
    static func connectFailureMessage(for error: Error) -> String {
        guard case WebRTCError.signalingRejected(let statusCode) = error else {
            return String(describing: error)
        }
        if statusCode == 502 {
            // GLKVM stops Janus when Video → Transfer is "WebRTC (Native)", so /janus/ws answers 502.
            return "The device's WebRTC video service is not running (HTTP 502 from /janus/ws). This happens when Video → Transfer is set to \"WebRTC (Native)\". Switch Video → Transfer to \"WebRTC\" in the device's web UI, then reconnect."
        }
        return "The device refused the video signaling connection (HTTP \(statusCode) from /janus/ws)."
    }
}

struct InputMessage: Codable {
    let type: String
    let timestamp: TimeInterval?
}

#else

@MainActor
final class WebRTCManager: NSObject, ObservableObject {
    @Published var isConnected = false
    @Published var isConnecting = false
    @Published var hasEverConnectedToStream = false
    @Published var isStreamStalled = false
    /// The KVM is reachable but the remote computer sends no picture, e.g. its display is asleep.
    @Published var hasNoVideoSignal = false
    @Published var lastDisconnectReason: String?
    @Published var lastVideoFrameAgeSeconds: Int?
    @Published var latency: Int = 0
    @Published var currentFrame: CVPixelBuffer?
    @Published var audioEnabled = false
    @Published var micEnabled = false
    
    func connect(to device: KVMDevice) async throws {
        isConnected = false
    }

    func reconnect(to device: KVMDevice) async {
        disconnect()
    }
    
    func sendInputEvent(_ event: InputEvent) {
    }
    
    func disconnect() {
        isConnected = false
        isConnecting = false
        hasEverConnectedToStream = false
        isStreamStalled = false
        hasNoVideoSignal = false
        lastDisconnectReason = nil
        lastVideoFrameAgeSeconds = nil
        latency = 0
        currentFrame = nil
    }
}

#endif

import Combine
import Foundation

/// Keeps a single retry loop for the authenticated viewer session.
@MainActor
final class SessionRecovery: ObservableObject {
    struct Signal: Equatable {
        let session: ObjectIdentifier?
        let healthy: Bool
        let interrupted: Bool
    }

    enum Phase: Equatable {
        case idle, waiting(Int), attempting, attention(String)

        var message: String? {
            switch self {
            case .idle: nil
            case .waiting(let seconds): "Connection lost. Retrying in \(seconds)s…"
            case .attempting: "Reconnecting…"
            case .attention(let message): message
            }
        }
    }

    enum Result { case retry, negotiating, attention(String) }
    typealias Sleep = @MainActor (Int) async throws -> Void
    private let sleep: Sleep
    private var worker: Task<Void, Never>?
    private var session: ObjectIdentifier?
    private var armed = false
    private var healthy = false
    @Published private(set) var phase: Phase = .idle

    init(sleep: @escaping Sleep = { try await Task.sleep(for: .seconds($0)) }) {
        self.sleep = sleep
    }

    func stop() {
        worker?.cancel()
        worker = nil
        armed = false
        phase = .idle
    }

    func update(_ signal: Signal, attempt: @escaping @MainActor () async -> Result) {
        if signal.session != session {
            stop()
            session = signal.session
        }
        guard session != nil else { return }
        healthy = signal.healthy
        if healthy {
            if phase != .attempting { stop() }
            armed = true
            return
        }
        guard armed, signal.interrupted, worker == nil, phase == .idle else { return }
        worker = Task {
            var delay = 2
            do {
                while !Task.isCancelled {
                    phase = .waiting(delay)
                    try await sleep(delay)
                    try Task.checkCancellation()
                    if healthy { break }
                    phase = .attempting
                    let result = await attempt()
                    try Task.checkCancellation()
                    switch result {
                    case .attention(let reason):
                        phase = .attention(reason)
                        worker = nil
                        return
                    case .negotiating:
                        // ICE can become ready after signaling has finished.
                        for _ in 0..<10 where !healthy {
                            try await sleep(1)
                            try Task.checkCancellation()
                        }
                    case .retry: break
                    }
                    if healthy { break }
                    delay = min(delay * 2, 30)
                }
                try Task.checkCancellation()
                worker = nil
                phase = .idle
            } catch {
                // stop() already invalidated this worker and may have started another.
            }
        }
    }
}

/// Tells a remote display that is off or asleep from a broken stream. Both stop the frames, but
/// only the second is fixed by reconnecting, and input has to stay available to wake the first.
struct StreamHealth {
    enum State { case flowing, checking, noSignal, stalled }

    static let frameTimeout: TimeInterval = 3
    static let firstFrameTimeout: TimeInterval = 5
    /// How long to wait for the KVM's answer before treating missing frames as a broken stream.
    static let answerTimeout: TimeInterval = 3
    /// How long "no signal" outlives the last offline answer, so video can resume by itself.
    static let resumeGrace: TimeInterval = 5
    static let checkInterval: TimeInterval = 2

    private(set) var state = State.flowing
    private var overdueSince: TimeInterval?
    private var offlineAt: TimeInterval?
    private var sourceIsOnline = false
    private var lastCheck: TimeInterval?

    mutating func update(now: TimeInterval, lastFrame: TimeInterval?, connectedAt: TimeInterval?) {
        let overdue = if let lastFrame {
            now - lastFrame > Self.frameTimeout
        } else if let connectedAt {
            now - connectedAt > Self.firstFrameTimeout
        } else {
            false
        }
        guard overdue else {
            self = StreamHealth()
            return
        }
        let since = overdueSince ?? now
        overdueSince = since
        if let offlineAt, now - offlineAt <= Self.resumeGrace {
            state = .noSignal
        } else if offlineAt == nil, !sourceIsOnline, now - since < Self.answerTimeout {
            state = .checking
        } else {
            state = .stalled
        }
    }

    /// True when the KVM should be asked about its video source; counts as asking.
    mutating func shouldCheckSource(now: TimeInterval) -> Bool {
        guard state != .flowing, lastCheck.map({ now - $0 >= Self.checkInterval }) ?? true else { return false }
        lastCheck = now
        return true
    }

    /// `online` is nil if the KVM did not answer or does not report its source.
    mutating func sourceAnswered(online: Bool?, now: TimeInterval) {
        guard state != .flowing, let online else { return }
        sourceIsOnline = online
        if !online { offlineAt = now }
    }
}

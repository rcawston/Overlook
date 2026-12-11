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

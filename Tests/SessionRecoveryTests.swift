import Foundation

@main
struct SessionRecoveryTests {
    @MainActor static func main() async throws {
        let objects = [NSObject(), NSObject()]
        let session = ObjectIdentifier(objects[0])
        let nextSession = ObjectIdentifier(objects[1])
        let good = SessionRecovery.Signal(session: session, healthy: true, interrupted: false)
        let lost = SessionRecovery.Signal(session: session, healthy: false, interrupted: true)
        var delays = [Int]()
        let recovery = SessionRecovery { seconds in
            delays.append(seconds)
            try await Task.sleep(for: .milliseconds(5))
        }
        var attempts = 0
        let attempt: @MainActor () async -> SessionRecovery.Result = {
            attempts += 1
            if attempts == 7 { return .attention("Sign in") }
            return .retry
        }
        recovery.update(lost, attempt: attempt)
        try await Task.sleep(for: .milliseconds(15))
        precondition(attempts == 0)
        recovery.update(good, attempt: attempt)
        recovery.update(lost, attempt: attempt)
        recovery.update(lost, attempt: attempt)
        for _ in 0..<200 where recovery.phase != .attention("Sign in") { try await Task.sleep(for: .milliseconds(3)) }
        precondition(delays == [2, 4, 8, 16, 30, 30, 30] && attempts == 7)
        recovery.update(lost, attempt: attempt)
        try await Task.sleep(for: .milliseconds(15))
        precondition(attempts == 7)
        recovery.update(good, attempt: attempt)
        recovery.update(lost, attempt: attempt)
        recovery.update(.init(session: nil, healthy: false, interrupted: false), attempt: attempt)
        try await Task.sleep(for: .milliseconds(15))
        precondition(attempts == 7 && recovery.phase == .idle)
        recovery.update(good, attempt: attempt)
        recovery.update(lost, attempt: attempt)
        recovery.update(.init(session: nextSession, healthy: false, interrupted: true), attempt: attempt)
        try await Task.sleep(for: .milliseconds(15))
        precondition(attempts == 7)
        recovery.update(good, attempt: attempt)
        recovery.update(lost) {
            attempts += 1
            recovery.update(good, attempt: attempt)
            return .negotiating
        }
        for _ in 0..<100 where attempts < 8 { try await Task.sleep(for: .milliseconds(3)) }
        precondition(attempts == 8 && recovery.phase == .idle)
        print("Recovery passed backoff, single retry loop, healthy recovery, auth pause, target changes and explicit disconnect.")
    }
}

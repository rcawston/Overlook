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
        checkStreamHealth()
        print("Recovery passed backoff, single retry loop, healthy recovery, auth pause, target changes and explicit disconnect. Stream health told a sleeping display from a broken stream.")
    }

    static func checkStreamHealth() {
        // A sleeping display: never stalled, however long it lasts, while the KVM says offline.
        var health = StreamHealth()
        health.update(now: 3, lastFrame: 0, connectedAt: 0)
        precondition(health.state == .flowing && !health.shouldCheckSource(now: 3))
        health.update(now: 4, lastFrame: 0, connectedAt: 0)
        precondition(health.state == .checking && health.shouldCheckSource(now: 4))
        precondition(!health.shouldCheckSource(now: 5) && health.shouldCheckSource(now: 6))
        for now in stride(from: 5.0, through: 600, by: 2) {
            health.sourceAnswered(online: false, now: now)
            health.update(now: now, lastFrame: 0, connectedAt: 0)
            precondition(health.state == .noSignal)
        }
        // The source is back: video gets a moment to resume, then it counts as stalled.
        health.sourceAnswered(online: true, now: 601)
        health.update(now: 603, lastFrame: 0, connectedAt: 0)
        precondition(health.state == .noSignal)
        var resumed = health
        resumed.update(now: 604, lastFrame: 603.5, connectedAt: 0)
        precondition(resumed.state == .flowing)
        health.update(now: 605, lastFrame: 0, connectedAt: 0)
        precondition(health.state == .stalled)
        // A display that goes to sleep during recovery ends the stall.
        health.sourceAnswered(online: false, now: 606)
        health.update(now: 606, lastFrame: 0, connectedAt: 0)
        precondition(health.state == .noSignal)

        // The source is online but no frames arrive: a broken stream, without further waiting.
        var broken = StreamHealth()
        broken.update(now: 5, lastFrame: nil, connectedAt: 0)
        precondition(broken.state == .flowing)
        broken.update(now: 5.5, lastFrame: nil, connectedAt: 0)
        broken.sourceAnswered(online: true, now: 5.6)
        broken.update(now: 5.6, lastFrame: nil, connectedAt: 0)
        precondition(broken.state == .stalled)

        // A KVM that does not answer, or does not report its source, still leads to recovery.
        var silent = StreamHealth()
        silent.update(now: 4, lastFrame: 0, connectedAt: 0)
        silent.sourceAnswered(online: nil, now: 5)
        silent.update(now: 6, lastFrame: 0, connectedAt: 0)
        precondition(silent.state == .checking)
        silent.update(now: 7, lastFrame: 0, connectedAt: 0)
        precondition(silent.state == .stalled)
    }
}

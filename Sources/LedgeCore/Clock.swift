import Foundation

/// Named `LedgeClock` because `Clock` would shadow `Swift.Clock`. Every "injected Clock" in the plan means this.
public protocol LedgeClock: Sendable {
    func now() -> Date
    func sleep(for: Duration) async throws
}

public struct SystemClock: LedgeClock {
    public init() {}
    public func now() -> Date { Date() }
    public func sleep(for duration: Duration) async throws { try await Task.sleep(for: duration) }
}

/// Test clock: time only moves when `advance(by:)` is called; sleepers resume once their deadline has passed.
public final class ManualClock: LedgeClock, @unchecked Sendable {
    private struct Sleeper { let id: UInt64; let deadline: Duration; let cont: CheckedContinuation<Void, Error> }
    private let lock = NSLock()
    private let origin: Date
    private var elapsed: Duration = .zero
    private var sleepers: [Sleeper] = []
    private var nextId: UInt64 = 0

    public init(start: Date = Date(timeIntervalSince1970: 1_700_000_000)) { origin = start }

    public func now() -> Date {
        let e = lock.withLock { elapsed }
        let c = e.components
        return origin.addingTimeInterval(Double(c.seconds) + Double(c.attoseconds) / 1e18)
    }

    /// Number of tasks currently suspended in `sleep(for:)` (tests wait on this before advancing).
    public var sleeperCount: Int { lock.withLock { sleepers.count } }

    public func sleep(for duration: Duration) async throws {
        let id = lock.withLock { () -> UInt64 in nextId += 1; return nextId }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    cont.resume(throwing: CancellationError())
                } else if duration <= .zero {
                    lock.unlock()
                    cont.resume()
                } else {
                    sleepers.append(Sleeper(id: id, deadline: elapsed + duration, cont: cont))
                    lock.unlock()
                }
            }
        } onCancel: {
            let hit = lock.withLock { () -> Sleeper? in
                guard let i = sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return sleepers.remove(at: i)
            }
            hit?.cont.resume(throwing: CancellationError())
        }
    }

    public func advance(by duration: Duration) {
        let due = lock.withLock { () -> [Sleeper] in
            elapsed += duration
            let ready = sleepers.filter { $0.deadline <= elapsed }
            sleepers.removeAll { $0.deadline <= elapsed }
            return ready
        }
        for s in due { s.cont.resume() }
    }
}

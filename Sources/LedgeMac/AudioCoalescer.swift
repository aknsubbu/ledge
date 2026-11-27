import Foundation
import LedgeCore

/// Leading write immediately, then trailing-edge: consecutive writes are at least `minInterval` apart and the
/// last submitted value always lands. Shared by `AudioService` (volume) and `DisplayService` (brightness).
public final class WriteCoalescer<V: Sendable>: @unchecked Sendable {
    private let core: Core

    public init(minInterval: TimeInterval, clock: LedgeClock, write: @escaping @Sendable (V) async throws -> Void) {
        core = Core(minInterval: minInterval, clock: clock, write: write)
    }

    public func submit(_ v: V) async { await core.submit(v) }

    private actor Core {
        private let minInterval: TimeInterval
        private let clock: LedgeClock
        private let write: @Sendable (V) async throws -> Void
        private var lastWrite: Date?
        private var pending: V?
        private var trailing: Task<Void, Never>?   // non-nil while a trailing flush is scheduled or running

        init(minInterval: TimeInterval, clock: LedgeClock, write: @escaping @Sendable (V) async throws -> Void) {
            self.minInterval = minInterval; self.clock = clock; self.write = write
        }

        func submit(_ v: V) async {
            if trailing != nil { pending = v; return }          // never write inline while a trailing write is owed
            let now = clock.now()
            if let last = lastWrite, now.timeIntervalSince(last) < minInterval {
                pending = v
                scheduleTrailing(after: minInterval - now.timeIntervalSince(last))
                return
            }
            lastWrite = now                                      // set before the write: reentrant submits see it
            try? await write(v)
        }

        private func scheduleTrailing(after seconds: TimeInterval) {
            trailing = Task { [weak self] in
                try? await self?.clock.sleep(for: .seconds(max(0, seconds)))
                await self?.flush()
            }
        }

        private func flush() async {
            while let v = pending {
                pending = nil
                lastWrite = clock.now()
                try? await write(v)
                guard pending != nil else { break }
                let wait = minInterval - clock.now().timeIntervalSince(lastWrite ?? clock.now())
                if wait > 0 { try? await clock.sleep(for: .seconds(wait)) }
            }
            trailing = nil
        }
    }
}

/// Clamps to 0...1; NaN and infinities are rejected with nil (callers map nil to `badRequest`).
func clampUnit(_ v: Double) -> Double? {
    guard v.isFinite else { return nil }
    return min(1, max(0, v))
}

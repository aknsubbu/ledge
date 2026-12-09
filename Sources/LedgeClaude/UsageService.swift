import Foundation
import LedgeCore
import LedgeProto

/// Plan usage from the usage API poll (`UsagePoller`, every 30 s) and the statusline `rate_limits`, plus per-session metrics forwarding.
/// Registers itself as `ClaudeShared.statuslineSink` in `start`; `ClaudeService.statusline` forwards every ingest here.
public final class UsageService: LedgeService, StatuslineSink, @unchecked Sendable {
    public let name = "usage"
    private let shared: ClaudeShared
    private let clock: LedgeClock
    private let metricsOverride: SessionMetricsUpdating?
    private let configOverride: ConfigStore?
    private let pollerSetting: PollerSetting

    private let lock = NSLock()
    private var store: UsageStore?
    private var tickTask: Task<Void, Never>?
    private var poller: UsagePoller?

    /// How plan usage is polled. Tests pass `.off` or `.custom`; the app uses `.live`.
    public enum PollerSetting { case live, off, custom(UsagePoller) }

    public init(shared: ClaudeShared = .shared, clock: LedgeClock = SystemClock(),
                metrics: SessionMetricsUpdating? = nil, config: ConfigStore? = nil, poller: PollerSetting = .live) {
        self.shared = shared; self.clock = clock; self.metricsOverride = metrics; self.configOverride = config
        self.pollerSetting = poller
    }

    public func start(hub: Hub) async {
        let store = UsageStore(config: configOverride ?? hub.config, clock: clock)
        await store.load()
        await store.setPublisher { slice in await hub.publish("usage", status: .ok, message: nil, data: slice) }
        let clock = clock
        let poller: UsagePoller? = switch pollerSetting {
        case .live: UsagePoller.live(logger: shared.logger)
        case .off: nil
        case .custom(let p): p
        }
        let task = Task {
            var first = true
            while !Task.isCancelled {
                if first { first = false } else {
                    do { try await clock.sleep(for: .seconds(30)) } catch { return }
                    await store.tick()
                }
                if let poller, let r = await poller.poll() {
                    await store.ingest(fiveHour: r.five, sevenDay: r.seven, asOf: r.asOf)
                }
            }
        }
        lock.withLock { self.store = store; self.tickTask = task; self.poller = poller }
        shared.statuslineSink = self
    }

    public func stop() async {
        let (store, task) = lock.withLock { () -> (UsageStore?, Task<Void, Never>?) in
            let r = (self.store, self.tickTask)
            self.tickTask = nil
            return r
        }
        task?.cancel()
        if (shared.statuslineSink as AnyObject?) === self { shared.statuslineSink = nil }
        await store?.flush()
    }

    public func handle(action: String, params: Data) async throws -> Data? { nil }

    public func statusline(_ ingest: StatuslineIngest) async {
        guard let (store, poller) = lock.withLock({ self.store.map { ($0, self.poller) } }) else { return }
        let snap = StatuslineParser.parse(ingest)
        let now = Int(clock.now().timeIntervalSince1970)
        // `ts` is unix ns at shim start; never trust a value from the future (it would pin a window as "freshest").
        let asOf = ingest.ts > 0 ? min(ingest.ts / 1_000_000_000, now) : now
        // While the usage API answers, its numbers are account-wide and current; a session's statusline can only
        // repeat what that session last saw, so it must not overwrite them.
        if await poller?.isFresh != true {
            await store.ingest(fiveHour: snap.fiveHour, sevenDay: snap.sevenDay, asOf: asOf)
        }
        guard let sessionId = snap.sessionId else { return }
        await (metricsOverride ?? shared.registry).update(MetricsUpdate(
            sessionId: sessionId, cwd: snap.cwd, claudePid: ingest.claudePid, tty: ingest.tty,
            contextPct: snap.contextPct, tokensIn: snap.tokensIn, tokensOut: snap.tokensOut, costUsd: snap.costUsd,
            linesAdded: snap.linesAdded, linesRemoved: snap.linesRemoved, model: snap.model,
            permissionMode: snap.permissionMode, ts: asOf))
    }
}

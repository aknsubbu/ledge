import Foundation
import Darwin
import LedgeCore
import LedgeProto

/// Unix-seconds start time of a process; `nil` = no such process.
public protocol ProcessInspecting: Sendable { func startTime(of pid: Int32) -> Int? }

/// Real inspector: `proc_pidinfo(PROC_PIDTBSDINFO).pbi_start_tvsec`.
public struct LibprocInspector: ProcessInspecting {
    public init() {}
    public func startTime(of pid: Int32) -> Int? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let n = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard n == size else { return nil }
        return Int(info.pbi_start_tvsec)
    }
}

/// Reaps sessions whose Claude process is gone (or whose pid was reused) and demotes long-silent live ones.
/// Produces no slice and no actions. Reasons passed to `SessionManaging.reap`: `processGone`, `pidReused`, `silent`.
public final class ReaperService: LedgeService, @unchecked Sendable {
    public let name = "reaper"
    static let interval: Duration = .seconds(10)
    static let demoteAfter = 3600
    static let silentReapAfter = 21_600

    private let managerOverride: SessionManaging?
    private let inspector: ProcessInspecting
    private let clock: LedgeClock
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var tracked: [String: (pid: Int, startedAt: Int)] = [:]

    public init() {
        managerOverride = nil; inspector = LibprocInspector(); clock = SystemClock()
    }

    init(manager: SessionManaging, inspector: ProcessInspecting, clock: LedgeClock = SystemClock()) {
        managerOverride = manager; self.inspector = inspector; self.clock = clock
    }

    public func start(hub: Hub) async {
        let manager: SessionManaging = managerOverride ?? ClaudeShared.shared.registry
        let clock = clock
        let t = Task { [weak self] in
            while !Task.isCancelled {
                do { try await clock.sleep(for: Self.interval) } catch { return }
                await self?.tick(manager: manager)
            }
        }
        lock.withLock { task = t }
    }

    public func stop() async {
        let t = lock.withLock { () -> Task<Void, Never>? in let t = task; task = nil; return t }
        t?.cancel()
    }

    public func handle(action: String, params: Data) async throws -> Data? { nil }

    func tick() async { await tick(manager: managerOverride ?? ClaudeShared.shared.registry) }

    func tick(manager: SessionManaging) async {
        let now = Int(clock.now().timeIntervalSince1970)
        let records = await manager.records()
        lock.withLock { tracked = tracked.filter { k, _ in records.contains { $0.id == k } } }
        for r in records {
            guard let pid = r.pid.flatMap({ Int32(exactly: $0) }) else {
                lock.withLock { tracked[r.id] = nil }
                if now - r.lastEventAt >= Self.silentReapAfter { await manager.reap(sessionId: r.id, reason: "silent") }
                continue
            }
            guard let start = inspector.startTime(of: pid) else {
                lock.withLock { tracked[r.id] = nil }
                await manager.reap(sessionId: r.id, reason: "processGone")
                continue
            }
            let known = lock.withLock { tracked[r.id] }
            if let known, known.pid == Int(pid), known.startedAt != start {
                lock.withLock { tracked[r.id] = nil }
                await manager.reap(sessionId: r.id, reason: "pidReused")
                continue
            }
            if known == nil || known?.pid != Int(pid) { lock.withLock { tracked[r.id] = (Int(pid), start) } }
            // `needsYou` without a held approval is a dialog open in the terminal; only an event may close it.
            if now - r.lastEventAt >= Self.demoteAfter, r.status != .idle, r.status != .needsYou, !r.hasPendingApproval {
                await manager.demote(sessionId: r.id)
            }
        }
    }
}

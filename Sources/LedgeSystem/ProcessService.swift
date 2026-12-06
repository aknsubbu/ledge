import Foundation
import LedgeCore
import LedgeProto

/// `procs` slice (top 8 by CPU, sampled every 2 s) and the guarded `proc.terminate` action.
public final class ProcessService: LedgeService, @unchecked Sendable {
    public let name = "process"

    private struct Key: Hashable { let pid: Int32; let startedAt: Int }
    private struct Baseline { let at: Date; let cpuNs: [Key: UInt64] }

    private static let topCount = 8
    private static let interval: Duration = .seconds(2)

    private let table: ProcessTableReading
    private let control: ProcessControlling
    private let clock: LedgeClock

    private let lock = NSLock()
    private var hub: Hub?
    private var task: Task<Void, Never>?
    private var baseline: Baseline?

    public convenience init() {
        self.init(table: LibprocTable(), control: PosixProcessControl(), clock: SystemClock())
    }

    init(table: ProcessTableReading, control: ProcessControlling, clock: LedgeClock = SystemClock()) {
        self.table = table
        self.control = control
        self.clock = clock
    }

    public func start(hub: Hub) async { await start(hub: hub, loop: true) }

    func start(hub: Hub, loop: Bool) async {
        lock.withLock { self.hub = hub }
        guard loop else { return }
        let t = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.sample()
                do { try await self.clock.sleep(for: Self.interval) } catch { return }
            }
        }
        lock.withLock { task = t }
    }

    public func stop() async {
        let t = lock.withLock { () -> Task<Void, Never>? in
            defer { task = nil }
            return task
        }
        t?.cancel()
    }

    // MARK: sampling

    func sample() async {
        guard let hub = lock.withLock({ self.hub }) else { return }
        let now = clock.now()
        let procs: [RawProc]
        do {
            procs = try table.list()
        } catch {
            await hub.publish("procs", status: .unavailable, message: "Process list unavailable", data: ProcsSlice?.none)
            return
        }
        let previous = lock.withLock { baseline }
        let wallNs = previous.map { now.timeIntervalSince($0.at) * 1e9 } ?? 0
        if previous != nil && wallNs <= 0 { return }
        let current = Dictionary(procs.map { (Key(pid: $0.pid, startedAt: $0.startedAt), $0.cpuTimeNs) }, uniquingKeysWith: { $1 })
        lock.withLock { baseline = Baseline(at: now, cpuNs: current) }
        guard let previous else {
            await hub.publish("procs", status: .loading, message: nil, data: ProcsSlice?.none)
            return
        }

        let ranked: [(proc: RawProc, pct: Double)] = procs.compactMap { p in
            guard let before = previous.cpuNs[Key(pid: p.pid, startedAt: p.startedAt)] else { return nil }
            let delta = p.cpuTimeNs >= before ? p.cpuTimeNs - before : 0
            return (p, Double(delta) / wallNs * 100)
        }
        .sorted { $0.pct != $1.pct ? $0.pct > $1.pct : $0.proc.pid < $1.proc.pid }
        .prefix(Self.topCount).map { $0 }

        let rows = ranked.map { item -> ProcRow in
            let p = item.proc
            return ProcRow(
                pid: Int(p.pid), startedAt: p.startedAt,
                name: ProcessRules.displayName(path: p.path, comm: p.comm, cwd: table.cwd(pid: p.pid)),
                group: ProcessRules.group(path: p.path, comm: p.comm),
                cpuPct: item.pct, rssBytes: Int(clamping: p.rssBytes),
                killable: ProcessRules.isKillable(p, ownUID: control.currentUID, ownPID: control.ownPID)
            )
        }
        await hub.publish("procs", status: .ok, message: nil, data: ProcsSlice(rows: rows))
    }

    // MARK: actions

    public func handle(action: String, params: Data) async throws -> Data? {
        guard action == "proc.terminate" else { return nil }
        guard let req = try? JSONDecoder().decode(ProcTerminateParams.self, from: params), let pid = Int32(exactly: req.pid) else {
            throw LedgeError(code: .badRequest, message: "invalid proc.terminate parameters")
        }
        // Re-validate the target now: the list the user clicked on may be seconds old (pid reuse).
        if pid <= 1 || pid == control.ownPID {
            throw LedgeError(code: .denied, message: "this process cannot be terminated")
        }
        guard let current = table.info(pid: pid) else {
            if let owner = table.owner(pid: pid), owner != control.currentUID {
                throw LedgeError(code: .denied, message: "this process cannot be terminated")
            }
            throw LedgeError(code: .notFound, message: "process no longer exists")
        }
        guard current.startedAt == req.startedAt else {
            throw LedgeError(code: .invalidState, message: "process changed since it was listed")
        }
        guard ProcessRules.isKillable(current, ownUID: control.currentUID, ownPID: control.ownPID) else {
            throw LedgeError(code: .denied, message: "this process cannot be terminated")
        }
        do {
            try control.signal(req.force ? SIGKILL : SIGTERM, pid: pid)
        } catch let e as POSIXError where e.code == .ESRCH {
            throw LedgeError(code: .notFound, message: "process no longer exists")
        } catch let e as POSIXError where e.code == .EPERM {
            throw LedgeError(code: .denied, message: "not permitted to signal this process")
        } catch {
            throw LedgeError(code: .internal, message: "could not signal process")
        }
        return Data("{}".utf8)
    }
}

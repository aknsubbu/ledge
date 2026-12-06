import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeSystem

func makeTestPaths() throws -> Paths {
    let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    let home = base.appendingPathComponent("lg-proc-\(UInt32.random(in: 0...0xFFFFFF))", isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return Paths(appSupport: home, dotLedge: home.appendingPathComponent("dot"))
}

func rawProc(
    _ pid: Int32, ppid: Int32 = 100, uid: UInt32 = 501, startedAt: Int = 100, comm: String = "proc",
    path: String? = nil, cpuNs: UInt64 = 0, rss: UInt64 = 1_000_000
) -> RawProc {
    RawProc(pid: pid, ppid: ppid, uid: uid, startedAt: startedAt, comm: comm, path: path ?? "/usr/bin/\(comm)", cpuTimeNs: cpuNs, rssBytes: rss)
}

final class FakeProcessTable: ProcessTableReading, @unchecked Sendable {
    private let lock = NSLock()
    private var procs: [RawProc]
    private var cwds: [Int32: String]
    private let restrictedOwners: [Int32: UInt32]
    private var failing = false
    private var cwdRequests: [Int32] = []

    init(_ procs: [RawProc] = [], cwds: [Int32: String] = [:], restrictedOwners: [Int32: UInt32] = [:]) {
        self.procs = procs
        self.cwds = cwds
        self.restrictedOwners = restrictedOwners
    }

    func set(_ procs: [RawProc]) { lock.withLock { self.procs = procs } }
    func setFailing(_ f: Bool) { lock.withLock { failing = f } }
    var requestedCwds: [Int32] { lock.withLock { cwdRequests } }

    func list() throws -> [RawProc] {
        try lock.withLock {
            if failing { throw POSIXError(.EPERM) }
            return procs
        }
    }
    func info(pid: Int32) -> RawProc? { lock.withLock { procs.first { $0.pid == pid } } }
    func owner(pid: Int32) -> UInt32? { restrictedOwners[pid] ?? info(pid: pid)?.uid }
    func cwd(pid: Int32) -> String? { lock.withLock { cwdRequests.append(pid); return cwds[pid] } }
}

final class FakeProcessControl: ProcessControlling, @unchecked Sendable {
    let currentUID: UInt32
    let ownPID: Int32
    private let lock = NSLock()
    private var _signals: [(Int32, Int32)] = []
    private var _error: POSIXError?

    init(uid: UInt32 = 501, ownPID: Int32 = 4242) { currentUID = uid; self.ownPID = ownPID }
    var signals: [(sig: Int32, pid: Int32)] { lock.withLock { _signals.map { (sig: $0.0, pid: $0.1) } } }
    func failNextSignals(with error: POSIXError?) { lock.withLock { _error = error } }
    func signal(_ sig: Int32, pid: Int32) throws {
        try lock.withLock {
            if let _error { throw _error }
            _signals.append((sig, pid))
        }
    }
}

func procsSlice(_ hub: Hub) async throws -> (status: SliceStatus, slice: ProcsSlice?) {
    guard let env = await hub.snapshot()["procs"] else { throw LedgeError(code: .notFound, message: "no procs slice") }
    guard let data = env.data else { return (env.status, nil) }
    let bytes = try JSONEncoder().encode(data)
    return (env.status, try JSONDecoder().decode(ProcsSlice.self, from: bytes))
}

func terminateParams(pid: Int32, startedAt: Int, force: Bool) -> Data {
    try! JSONEncoder().encode(ProcTerminateParams(pid: Int(pid), startedAt: startedAt, force: force))
}

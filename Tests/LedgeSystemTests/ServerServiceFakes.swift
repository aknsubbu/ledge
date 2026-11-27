import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeSystem

/// Shared, ordered record of the side effects a restart must sequence.
final class ServerEventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [String] = []
    func add(_ e: String) { lock.withLock { _events.append(e) } }
    var events: [String] { lock.withLock { _events } }
}

struct FakeServerError: Error {}

final class FakePortTable: PortTableReading, @unchecked Sendable {
    private let lock = NSLock()
    private var current: [Listener] = []
    private var failing = false
    private var logEmpty = false
    private var freeAfter: Int?
    private let log: ServerEventLog
    init(log: ServerEventLog) { self.log = log }

    func set(_ l: [Listener]) { lock.withLock { current = l } }
    func setFailing(_ f: Bool) { lock.withLock { failing = f } }
    /// From now on: keep reporting the old listeners for `calls` more reads, then report none (and log "listeners-empty").
    func scheduleFree(afterCalls calls: Int) { lock.withLock { freeAfter = calls; logEmpty = true } }

    func listeners() async throws -> [Listener] {
        let (result, empty) = try lock.withLock { () -> ([Listener], Bool) in
            if failing { throw FakeServerError() }
            if let n = freeAfter {
                if n <= 0 { current = []; freeAfter = nil } else { freeAfter = n - 1 }
            }
            return (current, current.isEmpty && logEmpty)
        }
        if empty { log.add("listeners-empty") }
        return result
    }
}

final class FakeOwners: ListenerOwnerResolving, @unchecked Sendable {
    private let lock = NSLock()
    private var table: [Int32: ListenerOwner] = [:]
    func set(_ pid: Int32, _ owner: ListenerOwner?) { lock.withLock { table[pid] = owner } }
    func owner(pid: Int32) -> ListenerOwner? { lock.withLock { table[pid] } }
}

final class ServerRecordingControl: ProcessControlling, @unchecked Sendable {
    let currentUID: UInt32
    let ownPID: Int32
    private let lock = NSLock()
    private var _signals: [(Int32, Int32)] = []
    private var _error: POSIXError?
    private let log: ServerEventLog
    var onSignal: (@Sendable () -> Void)?

    init(log: ServerEventLog, uid: UInt32 = 501, ownPID: Int32 = 9000) { self.log = log; currentUID = uid; self.ownPID = ownPID }
    var signals: [(sig: Int32, pid: Int32)] { lock.withLock { _signals.map { (sig: $0.0, pid: $0.1) } } }
    func failSignals(with e: POSIXError?) { lock.withLock { _error = e } }
    func signal(_ sig: Int32, pid: Int32) throws {
        try lock.withLock { if let _error { throw _error } }
        lock.withLock { _signals.append((sig, pid)) }
        log.add("\(sig == SIGTERM ? "terminate" : "signal\(sig)") \(pid)")
        onSignal?()
    }
}

struct SpawnCall: Equatable { let argv: [String]; let cwd: String?; let logPath: String? }

final class FakeSpawner: ProcessSpawning, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [SpawnCall] = []
    private let log: ServerEventLog
    var onSpawn: (@Sendable (SpawnCall) -> Void)?
    init(log: ServerEventLog) { self.log = log }
    var calls: [SpawnCall] { lock.withLock { _calls } }
    func spawnDetached(argv: [String], cwd: String?, logPath: String?) throws -> Int32 {
        let call = SpawnCall(argv: argv, cwd: cwd, logPath: logPath)
        lock.withLock { _calls.append(call) }
        log.add("spawn \(argv.joined(separator: " ")) cwd=\(cwd ?? "-") log=\(logPath ?? "-")")
        onSpawn?(call)
        return 31337
    }
}

final class FakeOpener: URLOpening, @unchecked Sendable {
    private let lock = NSLock()
    private var _urls: [URL] = []
    var urls: [URL] { lock.withLock { _urls } }
    func open(_ url: URL) async throws { lock.withLock { _urls.append(url) } }
}

final class FakeLogTail: LogTailReading, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    private var _requests: [String] = []
    func set(_ path: String, _ data: Data) { lock.withLock { files[path] = data } }
    var requests: [String] { lock.withLock { _requests } }
    func tail(path: String, maxBytes: Int) throws -> Data {
        try lock.withLock {
            _requests.append(path)
            guard let d = files[path] else { throw FakeServerError() }
            return d.count > maxBytes ? Data(d.suffix(maxBytes)) : d
        }
    }
}

final class ServerSettingsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var s: SettingsSlice
    init(_ s: SettingsSlice) { self.s = s }
    func set(pinned: [PinnedServer]) { lock.withLock { s.pinnedServers = pinned } }
    var value: SettingsSlice { lock.withLock { s } }
}

let serverBaseEpoch = 1_700_000_000

final class ServerListenerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var l: [Listener] = []
    var value: [Listener] { lock.withLock { l } }
    func append(_ x: Listener) { lock.withLock { l.append(x) } }
    func set(_ x: [Listener]) { lock.withLock { l = x } }
}

struct ServerRig {
    let svc: ServerService
    let hub: Hub
    let clock: ManualClock
    let ports: FakePortTable
    let owners: FakeOwners
    let control: ServerRecordingControl
    let spawner: FakeSpawner
    let opener: FakeOpener
    let tail: FakeLogTail
    let events: ServerEventLog
    let spy: LogSpy
    let settings: ServerSettingsBox
    let listenerBox: ServerListenerBox

    /// Adds a listener and its owner record (default: current uid, started 120 s before the clock's now).
    func add(pid: Int32, port: Int, command: String = "node", uid: UInt32 = 501, path: String? = "/opt/homebrew/bin/node",
             startedAt: Int = serverBaseEpoch - 120, resolvable: Bool = true) {
        listenerBox.append(Listener(pid: pid, command: command, port: port))
        ports.set(listenerBox.value)
        owners.set(pid, resolvable ? ListenerOwner(uid: uid, exePath: path, startedAt: startedAt) : nil)
    }
    func replace(_ l: [Listener]) { listenerBox.set(l); ports.set(l) }
    func publishedSlice() async throws -> (status: SliceStatus, slice: ServersSlice?, message: String?) {
        guard let env = await hub.snapshot()["servers"] else { throw LedgeError(code: .notFound, message: "no servers slice") }
        guard let data = env.data else { return (env.status, nil, env.message) }
        return (env.status, try JSONDecoder().decode(ServersSlice.self, from: JSONEncoder().encode(data)), env.message)
    }
    func rows() async throws -> [ServerRow] { try await publishedSlice().slice?.rows ?? [] }
    func row(_ key: String) async throws -> ServerRow? { try await rows().first { $0.key == key } }
}

func makeServerRig(pinned: [PinnedServer] = [], ownPID: Int32 = 9000) async throws -> ServerRig {
    let events = ServerEventLog()
    let hub = Hub(paths: try makeTestPaths())
    let clock = ManualClock(start: Date(timeIntervalSince1970: Double(serverBaseEpoch)))
    let ports = FakePortTable(log: events)
    let owners = FakeOwners()
    let control = ServerRecordingControl(log: events, ownPID: ownPID)
    let spawner = FakeSpawner(log: events)
    let opener = FakeOpener()
    let tail = FakeLogTail()
    let spy = LogSpy()
    let box = ServerSettingsBox(SettingsSlice(pinnedServers: pinned))
    let svc = ServerService(
        ports: ports, owners: owners, control: control, spawner: spawner, opener: opener, logTail: tail,
        clock: clock, logger: spy, settings: { box.value }
    )
    await svc.start(hub: hub, loop: false)
    return ServerRig(svc: svc, hub: hub, clock: clock, ports: ports, owners: owners, control: control, spawner: spawner,
                     opener: opener, tail: tail, events: events, spy: spy, settings: box, listenerBox: ServerListenerBox())
}

func serverKeyParams(_ key: String) -> Data { try! JSONEncoder().encode(ServerKeyParams(key: key)) }

/// A temp directory that exists (restart validates `cwd`); never the real home.
func serverTempDir() throws -> String { try makeTestPaths().appSupport.path }

private final class DoneFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    func set() { lock.withLock { v = true } }
    var value: Bool { lock.withLock { v } }
}

/// Runs `body` while stepping a `ManualClock` by `step` whenever something sleeps on it. Bounded: fails instead of spinning.
func serverDrive<T: Sendable>(
    _ clock: ManualClock, step: Duration = .milliseconds(250), _ body: @escaping @Sendable () async throws -> T
) async -> (result: Result<T, Error>, advances: Int) {
    let done = DoneFlag()
    let task = Task { () throws -> T in
        defer { done.set() }
        return try await body()
    }
    var advances = 0
    var spins = 0
    while !done.value {
        if clock.sleeperCount > 0 { clock.advance(by: step); advances += 1; spins = 0 } else { spins += 1 }
        if spins > 2_000_000 || advances > 1000 { task.cancel(); break }
        await Task.yield()
    }
    return (await task.result, advances)
}

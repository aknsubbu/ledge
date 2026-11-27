import Foundation
import LedgeCore
import LedgeProto

/// `servers` slice (pinned servers plus discovered dev servers, sampled every 5 s) and the
/// `server.open|stop|restart|logs` actions. Stop and restart re-validate their target at execution time.
public final class ServerService: LedgeService, @unchecked Sendable {
    public let name = "server"

    private struct Entry {
        var row: ServerRow
        /// Start time of the listening process when the row was built (unix seconds).
        var startedAt: Int?
    }

    private static let interval: Duration = .seconds(5)
    private static let pollInterval: Duration = .milliseconds(250)
    private static let freePortTimeout: TimeInterval = 5
    private static let logWindowBytes = 64 * 1024
    private static let logMaxLines = 200

    private let ports: any PortTableReading
    private let owners: any ListenerOwnerResolving
    private let control: any ProcessControlling
    private let spawner: any ProcessSpawning
    private let opener: any URLOpening
    private let logTail: any LogTailReading
    private let clock: any LedgeClock
    private let logger: any LedgeLogging
    private let settingsOverride: (@Sendable () async -> SettingsSlice)?

    private let lock = NSLock()
    private var hub: Hub?
    private var task: Task<Void, Never>?
    private var entries: [String: Entry] = [:]
    private var lastSlice: ServersSlice?
    private var reportedDuplicates = Set<String>()

    public convenience init() {
        self.init(
            ports: LsofPortTable(), owners: LibprocOwnerResolver(), control: PosixProcessControl(), spawner: PosixSpawner(),
            opener: WorkspaceURLOpener(), logTail: FileLogTail(), clock: SystemClock(), logger: StderrLogger()
        )
    }

    init(
        ports: any PortTableReading, owners: any ListenerOwnerResolving, control: any ProcessControlling,
        spawner: any ProcessSpawning, opener: any URLOpening, logTail: any LogTailReading,
        clock: any LedgeClock = SystemClock(), logger: any LedgeLogging = NullLogger(),
        settings: (@Sendable () async -> SettingsSlice)? = nil
    ) {
        self.ports = ports; self.owners = owners; self.control = control; self.spawner = spawner
        self.opener = opener; self.logTail = logTail; self.clock = clock; self.logger = logger
        self.settingsOverride = settings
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

    private func currentSettings() async -> SettingsSlice {
        if let settingsOverride { return await settingsOverride() }
        if let hub = lock.withLock({ hub }) { return await hub.settings() }
        return SettingsSlice()
    }

    // MARK: sampling

    func sample() async {
        guard let hub = lock.withLock({ self.hub }) else { return }
        let listeners: [Listener]
        do {
            listeners = try await ports.listeners()
        } catch {
            let last = lock.withLock { lastSlice }
            await hub.publish("servers", status: .error, message: "Port scan failed", data: last)
            return
        }
        let settings = await currentSettings()
        let now = Int(clock.now().timeIntervalSince1970)
        let (entries, slice) = buildRows(listeners: listeners, pinned: settings.pinnedServers, now: now)
        lock.withLock { self.entries = entries; lastSlice = slice }
        await hub.publish("servers", status: .ok, message: nil, data: slice)
    }

    private func buildRows(listeners: [Listener], pinned: [PinnedServer], now: Int) -> ([String: Entry], ServersSlice) {
        let ownPID = control.ownPID, uid = control.currentUID
        var ownerOf: [Int32: ListenerOwner] = [:]
        for pid in Set(listeners.map(\.pid)) { ownerOf[pid] = owners.owner(pid: pid) }
        // Ledge's own listener and OS listeners never become rows, not even for a pinned port.
        let candidates = listeners
            .filter { $0.pid != ownPID && !ServerFilter.isSystemListener(exePath: ownerOf[$0.pid]?.exePath, command: $0.command) }
            .sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }

        func canStop(_ pid: Int32) -> Bool { pid > 1 && pid != ownPID && ownerOf[pid]?.uid == uid }
        var entries: [String: Entry] = [:]
        var rows: [ServerRow] = []
        func add(_ row: ServerRow, startedAt: Int?) { entries[row.key] = Entry(row: row, startedAt: startedAt); rows.append(row) }

        var pinnedPorts = Set<Int>()
        for p in pinned {
            guard entries[p.key] == nil else {
                if lock.withLock({ reportedDuplicates.insert(p.key).inserted }) {
                    logger.log(.warn, "duplicate pinned server key \(p.key) ignored")
                }
                continue
            }
            pinnedPorts.insert(p.port)
            let onPort = candidates.filter { $0.port == p.port }
            let match = onPort.first { ownerOf[$0.pid]?.uid == uid } ?? onPort.first
            let owner = match.flatMap { ownerOf[$0.pid] }
            add(ServerRow(
                key: p.key, label: p.label, port: p.port, pid: match.map { Int($0.pid) },
                upSec: owner.map { max(0, now - $0.startedAt) }, state: match == nil ? .down : .up, source: .pinned,
                canOpen: match != nil, canStop: match.map { canStop($0.pid) } ?? false,
                canRestart: p.startCommand != nil, canLogs: p.logPath != nil
            ), startedAt: owner?.startedAt)
        }
        for l in candidates where !pinnedPorts.contains(l.port) {
            guard let owner = ownerOf[l.pid], owner.uid == uid else { continue }
            var key = "d:\(l.port)"
            if entries[key] != nil { key += "-\(l.pid)" }
            add(ServerRow(
                key: key, label: l.command, port: l.port, pid: Int(l.pid), upSec: max(0, now - owner.startedAt), state: .up,
                source: .discovered, canOpen: true, canStop: canStop(l.pid), canRestart: false, canLogs: false
            ), startedAt: owner.startedAt)
        }
        return (entries, ServersSlice(rows: rows))
    }

    // MARK: actions

    public func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "server.open": return try await open(key: try decodeKey(params))
        case "server.stop": return try await stopServer(key: try decodeKey(params))
        case "server.restart": return try await restart(key: try decodeKey(params))
        case "server.logs": return try await logs(key: try decodeKey(params))
        default: return nil
        }
    }

    private func decodeKey(_ params: Data) throws -> String {
        guard let req = try? JSONDecoder().decode(ServerKeyParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "invalid server action parameters")
        }
        return req.key
    }

    private func entry(_ key: String) throws -> Entry {
        guard let e = lock.withLock({ entries[key] }) else { throw LedgeError(code: .notFound, message: "unknown server") }
        return e
    }

    private func open(key: String) async throws -> Data {
        let e = try entry(key)
        guard e.row.state == .up, let url = URL(string: "http://localhost:\(e.row.port)") else {
            throw LedgeError(code: .invalidState, message: "server is not running")
        }
        do { try await opener.open(url) } catch { throw LedgeError(code: .unavailable, message: "could not open the browser") }
        return Data("{}".utf8)
    }

    private func stopServer(key: String) async throws -> Data {
        try await terminate(try entry(key))
        await sample()
        return Data("{}".utf8)
    }

    /// SIGTERM to the process that holds the port, after re-reading the listener table: the pid and its start time
    /// must still be the ones the user saw (pid reuse), it must be the user's own, and never Ledge or pid <= 1.
    private func terminate(_ e: Entry) async throws {
        let fresh: [Listener]
        do { fresh = try await ports.listeners() } catch { throw LedgeError(code: .unavailable, message: "port scan failed") }
        let onPort = fresh.filter { $0.port == e.row.port }
        if onPort.contains(where: { $0.pid == control.ownPID }) {
            throw LedgeError(code: .denied, message: "Ledge itself cannot be stopped")
        }
        guard e.row.state == .up, let shown = e.row.pid.flatMap({ Int32(exactly: $0) }) else {
            throw LedgeError(code: .invalidState, message: "server is not running")
        }
        guard e.row.canStop else { throw LedgeError(code: .denied, message: "this server cannot be stopped") }
        guard onPort.contains(where: { $0.pid == shown }), let owner = owners.owner(pid: shown), owner.startedAt == e.startedAt else {
            throw LedgeError(code: .invalidState, message: "server changed since it was listed")
        }
        guard owner.uid == control.currentUID, shown > 1, shown != control.ownPID else {
            throw LedgeError(code: .denied, message: "this server cannot be stopped")
        }
        do {
            try control.signal(SIGTERM, pid: shown)
        } catch let err as POSIXError where err.code == .ESRCH {
            throw LedgeError(code: .notFound, message: "server no longer exists")
        } catch let err as POSIXError where err.code == .EPERM {
            throw LedgeError(code: .denied, message: "not permitted to signal this server")
        } catch {
            throw LedgeError(code: .internal, message: "could not stop server")
        }
    }

    /// The start command, directory and log path come from settings only, never from the request.
    private func restart(key: String) async throws -> Data {
        let e = try entry(key)
        guard let pinned = await currentSettings().pinnedServers.first(where: { $0.key == key }),
              let command = pinned.startCommand, !command.isEmpty else {
            throw LedgeError(code: .unsupported, message: "only pinned servers with a start command can be restarted")
        }
        let cwd = pinned.cwd.map { expandTilde($0) }
        if let cwd {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else {
                throw LedgeError(code: .badRequest, message: "working directory does not exist")
            }
        }
        if e.row.state == .up {
            try await terminate(e)
            try await waitUntilFree(port: e.row.port)
        }
        do {
            _ = try spawner.spawnDetached(argv: ["/bin/zsh", "-lc", command], cwd: cwd, logPath: pinned.logPath.map { expandTilde($0) })
        } catch {
            throw LedgeError(code: .internal, message: "could not start server")
        }
        logger.log(.info, "restarted server \(key)")
        await sample()
        return Data("{}".utf8)
    }

    /// Polls the raw listener table (any pid, unfiltered, so a system listener cannot look like a free port).
    private func waitUntilFree(port: Int) async throws {
        let deadline = clock.now().addingTimeInterval(Self.freePortTimeout)
        while true {
            let listeners: [Listener]
            do { listeners = try await ports.listeners() } catch { throw LedgeError(code: .unavailable, message: "port scan failed") }
            if !listeners.contains(where: { $0.port == port }) { return }
            if clock.now() >= deadline { throw LedgeError(code: .internal, message: "port \(port) is still in use") }
            do { try await clock.sleep(for: Self.pollInterval) } catch { throw LedgeError(code: .internal, message: "restart cancelled") }
        }
    }

    private func logs(key: String) async throws -> Data {
        _ = try entry(key)
        guard let path = await currentSettings().pinnedServers.first(where: { $0.key == key })?.logPath else {
            throw LedgeError(code: .unsupported, message: "no log file configured for this server")
        }
        let data: Data
        do { data = try logTail.tail(path: expandTilde(path), maxBytes: Self.logWindowBytes) } catch {
            throw LedgeError(code: .unavailable, message: "log file is not readable")
        }
        var lines = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        // A full window was probably cut mid-line; drop that partial line unless it is all there is.
        if data.count >= Self.logWindowBytes && lines.count > 1 { lines.removeFirst() }
        return try JSONEncoder().encode(ServerLogsResult(lines: Array(lines.suffix(Self.logMaxLines))))
    }
}

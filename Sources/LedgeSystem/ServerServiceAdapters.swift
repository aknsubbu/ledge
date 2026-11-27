import AppKit
import Darwin
import Foundation
import LedgeCore

// Every OS access of the servers collector sits behind one of these protocols (plan: W2 test seam conventions).
// Signals reuse B2's `ProcessControlling` (signal / currentUID / ownPID).

protocol PortTableReading: Sendable {
    func listeners() async throws -> [Listener]
}

protocol ListenerOwnerResolving: Sendable {
    func owner(pid: Int32) -> ListenerOwner?
}

protocol ProcessSpawning: Sendable {
    /// Starts `argv` in its own session, stdin `/dev/null`, stdout+stderr appended to `logPath`; returns the pid.
    func spawnDetached(argv: [String], cwd: String?, logPath: String?) throws -> Int32
}

protocol URLOpening: Sendable {
    func open(_ url: URL) async throws
}

protocol LogTailReading: Sendable {
    /// At most the last `maxBytes` bytes of the file.
    func tail(path: String, maxBytes: Int) throws -> Data
}

struct LsofPortTable: PortTableReading {
    var runner: any CommandRunning = ProcessCommandRunner()

    func listeners() async throws -> [Listener] {
        let r = try await runner.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"], timeout: 4)
        // lsof exits 1 when nothing matched (and when one file errored); only unusable output is a failure.
        if r.stdout.isEmpty && r.status != 0 && r.status != 1 { throw POSIXError(.EIO) }
        return LsofParser.parse(String(decoding: r.stdout, as: UTF8.self))
    }
}

struct LibprocOwnerResolver: ListenerOwnerResolving {
    private let table = LibprocTable()
    func owner(pid: Int32) -> ListenerOwner? {
        table.info(pid: pid).map { ListenerOwner(uid: $0.uid, exePath: $0.path, startedAt: $0.startedAt) }
    }
}

struct PosixSpawner: ProcessSpawning {
    func spawnDetached(argv: [String], cwd: String?, logPath: String?) throws -> Int32 {
        guard let exe = argv.first else { throw POSIXError(.EINVAL) }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        if let logPath {
            posix_spawn_file_actions_addopen(&actions, 1, logPath, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        } else {
            posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
        }
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        if let cwd { posix_spawn_file_actions_addchdir_np(&actions, cwd) }
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))

        let cArgs = argv.map { strdup($0) } + [nil]
        defer { cArgs.forEach { free($0) } }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, exe, &actions, &attr, cArgs, environ)
        guard rc == 0 else { throw POSIXError(POSIXErrorCode(rawValue: rc) ?? .EIO) }
        // The child is ours until it exits; reap it so a stopped server does not linger as a zombie.
        DispatchQueue.global(qos: .utility).async { var status: Int32 = 0; waitpid(pid, &status, 0) }
        return pid
    }
}

struct WorkspaceURLOpener: URLOpening {
    func open(_ url: URL) async throws {
        let ok = await MainActor.run { NSWorkspace.shared.open(url) }
        if !ok { throw POSIXError(.EIO) }
    }
}

struct FileLogTail: LogTailReading {
    func tail(path: String, maxBytes: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0)
        return try handle.readToEnd() ?? Data()
    }
}

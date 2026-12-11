import Darwin
import Foundation

private var gChild: pid_t = 0
private var gTermAt: UInt64 = 0          // monotonic ns of the first forwarded termination signal, 0 = none

private func forwardSignal(_ sig: Int32) {
    if gChild > 0 { kill(gChild, sig) }
    if gTermAt == 0 { gTermAt = clock_gettime_nsec_np(CLOCK_MONOTONIC) }
}

/// `ledge-statusline`: runs the user's original statusLine command with the same stdin/environment and lets it write
/// to our stdout and stderr directly (byte-identical passthrough), while posting a copy of stdin to Ledge from a
/// second thread under a 150 ms cap. Exits with the original's status.
public enum StatuslineMain {
    public static let retainLimit = 64 * 1024 * 1024
    public static let maxIngest = 4 * 1024 * 1024
    public static let ingestCap = 0.150
    static let killAfterTermination: UInt64 = 1_000_000_000
    /// Set for the original command. Finding it already set means that command ran us, so running it again would
    /// never end.
    static let wrappedFlag = "LEDGE_STATUSLINE_WRAPPED"

    /// The saved original `statusLine` object (`{"type":"command","command":…}`), or nil.
    static func originalCommand(env: ShimEnv) -> String? {
        guard let data = FileManager.default.contents(atPath: ShimPaths.originalStatusline(env: env)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["type"] as? String == "command",
              let command = obj["command"] as? String,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return command
    }

    public static func run(arguments: [String] = CommandLine.arguments, env: ShimEnv = .process,
                           tree: ProcessTree = SystemProcessTree()) -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        let input = StdinReader.read(retainLimit: retainLimit, deadline: .after(5))
        let stdinBytes = input.bytes
        let start = Deadline.monotonicNow()

        let postIngest: () -> Void = {
            guard stdinBytes.count <= maxIngest, let payload = HookEnvelope.validPayload(stdinBytes) else { return }
            let (pid, tty) = ClaudeAncestry.discover(parent: getppid(), shimPid: getpid(), tree: tree)
            let body = HookEnvelope.statusline(payload: payload, claudePid: pid, tty: tty, tsNs: HookEnvelope.unixNs())
            _ = UDSClient.post(socketPath: ShimPaths.ingestSocket(env: env), urlPath: "/ingest/statusline", body: body,
                               overall: .after(ingestCap, from: start), connectCap: ingestCap, replyWait: HookMain.nonDecisionReplyWait)
        }

        guard env[wrappedFlag] == nil, let command = originalCommand(env: env), let child = spawn(command: command) else {
            postIngest()   // nothing to wrap: print nothing, still feed Ledge
            return 0
        }
        gChild = child.pid
        for sig in [SIGTERM, SIGINT, SIGHUP] { signal(sig) { forwardSignal($0) } }

        let thread = ShimThread(postIngest)
        feed(fd: child.stdin, bytes: stdinBytes)
        let status = wait(for: child.pid)
        if let thread { thread.join() } else { postIngest() }

        if status & 0x7f == 0 { return (status >> 8) & 0xff }   // exited
        return 128 + (status & 0x7f)                            // signaled
    }

    private static func spawn(command: String) -> (pid: pid_t, stdin: Int32)? {
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { return nil }
        _ = fcntl(fds[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(fds[1], F_SETFD, FD_CLOEXEC)

        var actions: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&actions)
        posix_spawn_file_actions_adddup2(&actions, fds[0], 0)
        var attr: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attr)
        var sigdef = sigset_t()
        sigemptyset(&sigdef)
        sigaddset(&sigdef, SIGPIPE)          // we ignore SIGPIPE; the original must keep the default
        posix_spawnattr_setsigdefault(&attr, &sigdef)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSIGDEF))
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attr) }

        let argv: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sh"), strdup("-c"), strdup(command), nil]
        defer { argv.forEach { free($0) } }
        setenv(wrappedFlag, "1", 1)
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, "/bin/sh", &actions, &attr, argv, environ)
        close(fds[0])
        guard rc == 0 else { close(fds[1]); return nil }
        return (pid, fds[1])
    }

    /// Feeds the original's stdin; stdout/stderr are inherited, so there is nothing to drain and no deadlock.
    private static func feed(fd: Int32, bytes: [UInt8]) {
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var off = 0
        while off < bytes.count {
            let n = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + off, bytes.count - off) }
            if n > 0 { off += n; continue }
            if n < 0 && errno == EINTR { continue }
            guard n < 0 && errno == EAGAIN else { break }       // EPIPE: the original stopped reading
            _ = waitFor(fd: fd, events: Int16(POLLOUT), deadline: .after(0.1))
            enforceKillTimeout()
        }
        close(fd)
    }

    private static func enforceKillTimeout() {
        let t = gTermAt
        if t != 0, clock_gettime_nsec_np(CLOCK_MONOTONIC) &- t > killAfterTermination { kill(gChild, SIGKILL) }
    }

    private static func wait(for pid: pid_t) -> Int32 {
        var status: Int32 = 0
        while true {
            let r = waitpid(pid, &status, gTermAt == 0 ? 0 : WNOHANG)
            if r == pid { return status }
            if r < 0 && errno != EINTR { return 0 }
            if r == 0 { enforceKillTimeout(); usleep(5_000) }
        }
    }
}

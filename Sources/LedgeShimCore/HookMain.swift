import Darwin

/// `ledge-hook <Event>`: forwards Claude's hook stdin to Ledge and, for `PermissionRequest` only, prints the decision.
/// Fails open: every error path ends in exit 0 with empty stdout and nothing on stderr.
public enum HookMain {
    public static let maxStdin = 4 * 1024 * 1024
    public static let defaultMaxWait = 90.0
    /// Connect + write cap, and the overall budget for non-decision events (S5).
    public static let connectCap = 0.150
    /// Non-decision events wait at most this long for the reply (S5: 150 ms gives p95 178 ms).
    public static let nonDecisionReplyWait = 0.020

    public static func maxWait(env: ShimEnv) -> Double {
        guard let s = env["LEDGE_HOOK_MAX_WAIT"], let v = Double(s), v.isFinite, v > 0, v < 86_400 else { return defaultMaxWait }
        return v
    }

    public static func isValidEvent(_ s: String) -> Bool {
        !s.isEmpty && s.utf8.count <= 64 && s.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 95 }
    }

    public static func run(arguments: [String] = CommandLine.arguments, env: ShimEnv = .process,
                           tree: ProcessTree = SystemProcessTree()) -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        signal(SIGTERM) { _ in _exit(0) }   // Claude's hook timeout: leave quietly, never with a crash report
        signal(SIGHUP) { _ in _exit(0) }
        signal(SIGINT) { _ in _exit(0) }

        guard arguments.count >= 2, isValidEvent(arguments[1]) else { return 0 }
        let event = arguments[1]

        let input = StdinReader.read(retainLimit: maxStdin, deadline: .after(5))
        guard input.status == .eof, let payload = HookEnvelope.validPayload(input.bytes) else { return 0 }

        let (claudePid, tty) = ClaudeAncestry.discover(parent: getppid(), shimPid: getpid(), tree: tree)
        let tmux = (env["TMUX"] ?? "").isEmpty == false
        let body = HookEnvelope.hook(event: event, payload: payload, claudePid: claudePid, tty: tty,
                                     termProgram: env["TERM_PROGRAM"], tmux: tmux, tsNs: HookEnvelope.unixNs())

        let isDecision = event == "PermissionRequest"
        let overall = Deadline.after(isDecision ? maxWait(env: env) : connectCap)
        let reply = UDSClient.post(socketPath: ShimPaths.ingestSocket(env: env), urlPath: "/ingest/hook", body: body,
                                   overall: overall, connectCap: connectCap,
                                   replyWait: isDecision ? nil : nonDecisionReplyWait)
        if isDecision, let reply, reply.status == 200, let out = HookReplyParser.stdout(forReplyBody: reply.body) {
            writeAll(fd: 1, out)
        }
        return 0
    }
}

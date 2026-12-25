import Darwin
import Foundation
import LedgeProto

/// Forwards hook stdin and renders a permission decision in the calling agent's format.
public enum HookMain {
    private static let terminationSignals = [SIGTERM, SIGHUP, SIGINT]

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
        // Block termination while choosing the handler so a pending signal gets the agent's fallback.
        var mask = sigset_t()
        for sig in terminationSignals { sigaddset(&mask, sig) }
        sigprocmask(SIG_BLOCK, &mask, nil)
        signal(SIGPIPE, SIG_IGN)

        let options = arguments.dropFirst()
        let agentFlag = options.firstIndex(of: "--agent")
        let agent = agentFlag.flatMap { options[($0 + 1)...].first }.flatMap(AgentKind.init(rawValue:))
        installSignalHandlers(agent: agent, mask: mask)
        sigprocmask(SIG_UNBLOCK, &mask, nil)

        if agentFlag != nil && (agent == nil || agent == .claude) { return 0 }
        if agentFlag == nil && env["GROK_HOOK_EVENT"] != nil { return 0 }

        if let output = response(options: options, agent: agent, env: env, tree: tree) {
            // Commit to one reply. A late signal must never append a second JSON object.
            if agent == .grok || agent == .antigravity {
                for sig in terminationSignals { signal(sig, SIG_IGN) }
            }
            let complete = output.withUnsafeBytes { buffer in
                guard let base = buffer.baseAddress else { return true }
                return writeAll(fd: STDOUT_FILENO, bytes: base, count: buffer.count)
            }
            if !complete && agent == .grok { return 2 }
        }
        return 0
    }

    private static func response(options: ArraySlice<String>, agent: AgentKind?, env: ShimEnv,
                                 tree: ProcessTree) -> [UInt8]? {
        let fallback = AgentReply.stdout(agent ?? .claude, .none, message: nil)
        guard let event = options.first, isValidEvent(event) else { return fallback }
        var wait = agent == nil ? maxWait(env: env) : 60.0  // default 50-second hold plus 10 seconds
        if agent != nil, let flag = options.firstIndex(of: "--wait") {
            guard let raw = options[(flag + 1)...].first, let seconds = Double(raw),
                  seconds.isFinite, seconds > 0, seconds < 86_400 else { return fallback }
            wait = seconds
        }

        let input = StdinReader.read(retainLimit: maxStdin, deadline: .after(5))
        guard input.status == .eof, let payload = HookEnvelope.validPayload(input.bytes) else { return fallback }
        if let agent {
            guard let object = HookEnvelope.agentObject(payload) else { return fallback }
            if agent == .grok {
                let modeKeys = ["permission_mode", "permissionMode"]
                let presentModes = modeKeys.compactMap { object[$0] }
                let modesDisagree = presentModes.count == 2 && !jsonValuesEqual(presentModes[0], presentModes[1])
                if !modesDisagree, let mode = presentModes.first as? String, mode != "bypassPermissions" {
                    return Array(#"{"decision":"defer"}"#.utf8)
                }
                if !modesDisagree {
                    let toolValues = ["tool_name", "toolName"].compactMap { object[$0] }
                    if !toolValues.isEmpty,
                       toolValues.allSatisfy({ ($0 as? String).map(AgentReply.grokReadTools.contains) ?? false }) {
                        return AgentReply.stdout(.grok, .allow, message: nil)
                    }
                }
            }
        }

        let (claudePid, tty) = agent == .codex ? (nil, nil) : ClaudeAncestry.discover(parent: getppid(), shimPid: getpid(), tree: tree)
        let tmux = (env["TMUX"] ?? "").isEmpty == false
        let body = HookEnvelope.hook(event: event, payload: payload, claudePid: claudePid, tty: tty,
                                     termProgram: env["TERM_PROGRAM"], tmux: tmux, tsNs: HookEnvelope.unixNs(), agent: agent)

        let isDecision = HookIngest.requiresDecision(event: event, agent: agent)
        let overall = Deadline.after(isDecision ? wait : connectCap)
        let reply = UDSClient.post(socketPath: ShimPaths.ingestSocket(env: env), urlPath: "/ingest/hook", body: body,
                                   overall: overall, connectCap: connectCap,
                                   replyWait: isDecision ? nil : nonDecisionReplyWait)
        guard isDecision, let reply, reply.status == 200 else { return fallback }
        if agent != nil, HookEnvelope.agentObject(reply.body[...]) == nil { return fallback }
        let (decision, message, updates) = HookReplyParser.parse(reply.body)
        return AgentReply.stdout(agent ?? .claude, decision, message: message, updates: updates)
    }

    private static func jsonValuesEqual(_ a: Any, _ b: Any) -> Bool {
        guard let da = try? JSONSerialization.data(withJSONObject: [a], options: [.sortedKeys]),
              let db = try? JSONSerialization.data(withJSONObject: [b], options: [.sortedKeys]) else {
            return false
        }
        return da == db
    }

    private static func installSignalHandlers(agent: AgentKind?, mask: sigset_t) {
        var action = sigaction()
        action.sa_mask = mask
        switch agent {
        case .grok: action.__sigaction_u.__sa_handler = { _ in
            let reply = AgentReply.grokNone
            _exit(writeAll(fd: STDOUT_FILENO, bytes: reply.utf8Start, count: reply.utf8CodeUnitCount) ? 0 : 2)
        }
        case .antigravity: action.__sigaction_u.__sa_handler = { _ in HookMain.exitWithReply(AgentReply.antigravityNone) }
        default: action.__sigaction_u.__sa_handler = { _ in _exit(0) }
        }
        for sig in terminationSignals { sigaction(sig, &action, nil) }
    }

    private static func exitWithReply(_ reply: StaticString) -> Never {
        _ = write(STDOUT_FILENO, reply.utf8Start, reply.utf8CodeUnitCount)
        _exit(0)
    }
}

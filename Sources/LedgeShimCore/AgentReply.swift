import LedgeProto

enum AgentReply {
    enum Decision: String { case allow, deny, none }

    static let grokReadTools: Set<String> = [
        "read_file", "list_dir", "grep", "todo_write", "get_command_or_subagent_output"
    ]

    // Static storage lets the signal handlers write these same bytes without allocating.
    static var grokNone: StaticString { #"{"decision":"deny","reason":"No answer from Ledge"}"# }
    static var antigravityNone: StaticString { #"{"decision":"ask"}"# }

    /// A message is the validated JSON string literal from the reply, excluding its quotes.
    static func stdout(_ agent: AgentKind, _ decision: Decision, message: [UInt8]?, updates: [UInt8]? = nil) -> [UInt8]? {
        switch decision {
        case .none:
            switch agent {
            case .grok: return grokNone.withUTF8Buffer { Array($0) }
            case .antigravity: return antigravityNone.withUTF8Buffer { Array($0) }
            case .claude, .codex, .copilot: return nil
            }
        case .allow:
            switch agent {
            case .claude, .codex:
                var bytes = Array(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow""#.utf8)
                if agent == .claude, let updates {
                    bytes += Array(#","updatedPermissions":"#.utf8) + updates
                }
                return bytes + Array("}}}".utf8)
            case .copilot: return Array(#"{"behavior":"allow"}"#.utf8)
            case .antigravity, .grok: return Array(#"{"decision":"allow"}"#.utf8)
            }
        case .deny:
            let literal = message.flatMap { $0.isEmpty ? nil : $0 } ?? Array("Denied from Ledge".utf8)
            switch agent {
            case .claude, .codex:
                return Array(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":""#.utf8)
                    + literal + Array(#""}}}"#.utf8)
            case .copilot:
                return Array(#"{"behavior":"deny","message":""#.utf8) + literal + Array(#""}"#.utf8)
            case .antigravity, .grok:
                return Array(#"{"decision":"deny","reason":""#.utf8) + literal + Array(#""}"#.utf8)
            }
        }
    }
}

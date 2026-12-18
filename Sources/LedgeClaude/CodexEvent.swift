import Foundation
import LedgeProto

/// Only PermissionRequest can ask for a decision. Other hooks are observations,
/// including PreToolUse, which can arrive while a parallel tool waits for approval.
enum CodexEvent: String, CaseIterable {
    case start = "SessionStart", prompt = "UserPromptSubmit", end = "SessionEnd"
    case preTool = "PreToolUse", postTool = "PostToolUse", permission = "PermissionRequest"
    case stop = "Stop", interrupt = "Interrupt"

    var closesTurn: Bool { self == .stop || self == .interrupt || self == .end }

    /// Do not put prompt text, tool responses, patch bodies or transcripts on the card.
    func apply(_ payload: JSONValue, to session: inout Session) {
        if let model = payload["model"]?.stringValue { session.model = Self.line(model) }
        if let mode = payload["permission_mode"]?.stringValue { session.permissionMode = Self.line(mode) }
        switch self {
        case .start:
            // SessionStart can also signal compaction during an active turn.
            if session.activity.isEmpty { session.activity = "Session started" }
        case .prompt:
            session.status = .working
            session.activity = "Thinking…"
        case .preTool, .permission, .postTool:
            session.status = .working
            let tool = payload["tool_name"]?.stringValue ?? "Tool"
            let input = payload["tool_input"]
            switch tool {
            case "Bash", "bash", "exec_command":
                let command = input?["command"]?.stringValue ?? input?["cmd"]?.stringValue
                session.activity = command.map { Self.line("$ " + $0) } ?? tool
            case "apply_patch": session.activity = self == .postTool ? "Patch finished" : "Applying patch"
            default: session.activity = Self.line(tool)
            }
        case .stop:
            session.status = .done
            session.activity = "Done"
        case .interrupt:
            session.status = .idle
            session.activity = "Interrupted"
        case .end: break
        }
    }

    private static func line(_ value: String) -> String {
        ToolSummarizer.sanitize(StatusMachine.oneLine(value, limit: ToolSummarizer.summaryLimit, fallback: ""))
    }
}

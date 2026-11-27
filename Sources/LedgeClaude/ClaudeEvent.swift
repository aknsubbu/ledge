import Foundation
import LedgeProto

enum ClaudeEventKind: Equatable, Sendable {
    case sessionStart, sessionEnd, userPromptSubmit, preToolUse, postToolUse, permissionRequest, stop
    case notification(NotificationType)
    case other
}

/// The parts of a hook payload C2 cares about. Prompt text is never read; tool input is kept in memory only.
struct ClaudeEvent: Sendable {
    var kind: ClaudeEventKind
    var sessionId: String
    var agentId: String?
    var cwd: String?
    var tool: String?
    var toolInput: JSONValue?
    var lastAssistantMessage: String?
    var permissionMode: String?
    var model: String?

    init(kind: ClaudeEventKind, sessionId: String, agentId: String? = nil, cwd: String? = nil, tool: String? = nil,
         toolInput: JSONValue? = nil, lastAssistantMessage: String? = nil, permissionMode: String? = nil, model: String? = nil) {
        self.kind = kind; self.sessionId = sessionId; self.agentId = agentId; self.cwd = cwd; self.tool = tool
        self.toolInput = toolInput; self.lastAssistantMessage = lastAssistantMessage
        self.permissionMode = permissionMode; self.model = model
    }

    /// `nil` when the payload has no session id (nothing to attach the event to).
    init?(_ i: HookIngest) {
        guard let sid = i.sessionId, !sid.isEmpty else { return nil }
        let kind: ClaudeEventKind
        switch i.event {
        case "SessionStart": kind = .sessionStart
        case "SessionEnd": kind = .sessionEnd
        case "UserPromptSubmit": kind = .userPromptSubmit
        case "PreToolUse": kind = .preToolUse
        case "PostToolUse", "PostToolUseFailure": kind = .postToolUse
        case "PermissionRequest": kind = .permissionRequest
        case "Stop": kind = .stop
        case "Notification": kind = .notification(i.notificationType ?? .unknown)
        default: kind = .other
        }
        self.init(kind: kind, sessionId: sid, agentId: i.agentId, cwd: i.payload["cwd"]?.stringValue,
                  tool: i.payload["tool_name"]?.stringValue, toolInput: i.payload["tool_input"],
                  lastAssistantMessage: i.payload["last_assistant_message"]?.stringValue,
                  permissionMode: i.payload["permission_mode"]?.stringValue,
                  model: i.event == "SessionStart" ? i.payload["model"]?.stringValue : nil)
    }

    /// PermissionRequest carries no `tool_use_id`, so a call is matched on tool name + input (identical parallel calls are an accepted edge).
    var matchKey: Int? {
        guard let tool else { return nil }
        var h = Hasher()
        h.combine(tool)
        if let toolInput, let data = try? JSONEncoder().encode(toolInput) { h.combine(data) }
        return h.finalize()
    }

    var toolActivity: String? {
        guard let tool else { return nil }
        return ToolSummarizer.summarize(tool: tool, input: toolInput, cwd: cwd ?? "").summary
    }
}

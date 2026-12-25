import Foundation

/// `notification_type` of a `Notification` hook. Unknown raw values map to `.unknown`.
public enum NotificationType: String, Codable, Sendable, Equatable, CaseIterable {
    case permissionPrompt = "permission_prompt"
    case idlePrompt = "idle_prompt"
    case elicitationDialog = "elicitation_dialog"
    case agentNeedsInput = "agent_needs_input"
    case unknown

    public init(rawValue: String) {
        switch rawValue {
        case "permission_prompt": self = .permissionPrompt
        case "idle_prompt": self = .idlePrompt
        case "elicitation_dialog": self = .elicitationDialog
        case "agent_needs_input": self = .agentNeedsInput
        default: self = .unknown
        }
    }

    public init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }
}

/// `POST /ingest/hook` body (index 3.5). `payload` is the calling agent's raw stdin JSON.
public struct HookIngest: Codable, Sendable, Equatable {
    public var v: Int
    public var event: String
    public var payload: JSONValue
    public var claudePid: Int?
    public var tty: String?
    public var termProgram: String?
    public var tmux: Bool?
    public var ts: Int   // unix ns at shim start
    public var agent: AgentKind?

    public init(v: Int = 1, event: String, payload: JSONValue, claudePid: Int? = nil, tty: String? = nil,
                termProgram: String? = nil, tmux: Bool? = nil, ts: Int, agent: AgentKind? = nil) {
        self.v = v; self.event = event; self.payload = payload; self.claudePid = claudePid
        self.tty = tty; self.termProgram = termProgram; self.tmux = tmux; self.ts = ts
        self.agent = agent
    }

    public var sessionId: String? { payload["session_id"]?.stringValue }
    /// Keep the shim's wait budget and the server's reply format in sync.
    public static func requiresDecision(event: String, agent: AgentKind?) -> Bool {
        switch agent ?? .claude {
        case .claude, .codex: return event == "PermissionRequest"
        case .copilot, .antigravity, .grok: return true
        }
    }
    public var agentId: String? { payload["agent_id"]?.stringValue }
    /// Set for `Notification` hooks; unknown values decode to `.unknown`.
    public var notificationType: NotificationType? {
        payload["notification_type"]?.stringValue.map { NotificationType(rawValue: $0) }
    }
}

/// 200 body for a held `PermissionRequest`.
public struct HookReply: Codable, Sendable, Equatable {
    public enum Decision: String, Codable, Sendable, Equatable, CaseIterable {
        case allow, deny, none
    }
    public var decision: Decision
    public var message: String?
    /// Claude Code permission updates to apply with an `allow` ("Allow for this session").
    public var updatedPermissions: [JSONValue]?
    public init(decision: Decision, message: String? = nil, updatedPermissions: [JSONValue]? = nil) {
        self.decision = decision; self.message = message; self.updatedPermissions = updatedPermissions
    }
}

/// `POST /ingest/statusline` body.
public struct StatuslineIngest: Codable, Sendable, Equatable {
    public var v: Int
    public var payload: JSONValue
    public var claudePid: Int?
    public var tty: String?
    public var ts: Int

    public init(v: Int = 1, payload: JSONValue, claudePid: Int? = nil, tty: String? = nil, ts: Int) {
        self.v = v; self.payload = payload; self.claudePid = claudePid; self.tty = tty; self.ts = ts
    }

    /// Typed view of the raw payload; unknown keys are ignored here but stay in `payload`.
    public func decodedPayload() throws -> StatuslinePayload {
        try JSONDecoder().decode(StatuslinePayload.self, from: JSONEncoder().encode(payload))
    }
}

public struct StatuslineModel: Codable, Sendable, Equatable {
    public var id: String?
    public var displayName: String?
    public init(id: String? = nil, displayName: String? = nil) { self.id = id; self.displayName = displayName }
    enum CodingKeys: String, CodingKey { case id; case displayName = "display_name" }
}
public struct StatuslineWorkspace: Codable, Sendable, Equatable {
    public var currentDir: String?
    public var projectDir: String?
    public init(currentDir: String? = nil, projectDir: String? = nil) { self.currentDir = currentDir; self.projectDir = projectDir }
    enum CodingKeys: String, CodingKey { case currentDir = "current_dir"; case projectDir = "project_dir" }
}
public struct StatuslineCost: Codable, Sendable, Equatable {
    public var totalCostUsd: Double?
    public var totalLinesAdded: Int?
    public var totalLinesRemoved: Int?
    public init(totalCostUsd: Double? = nil, totalLinesAdded: Int? = nil, totalLinesRemoved: Int? = nil) {
        self.totalCostUsd = totalCostUsd; self.totalLinesAdded = totalLinesAdded; self.totalLinesRemoved = totalLinesRemoved
    }
    enum CodingKeys: String, CodingKey {
        case totalCostUsd = "total_cost_usd"; case totalLinesAdded = "total_lines_added"; case totalLinesRemoved = "total_lines_removed"
    }
}
/// Every field may be `null` early in a session.
public struct StatuslineContextWindow: Codable, Sendable, Equatable {
    public var usedPercentage: Double?
    public var contextWindowSize: Int?
    public var totalInputTokens: Int?
    public var totalOutputTokens: Int?
    public init(usedPercentage: Double? = nil, contextWindowSize: Int? = nil, totalInputTokens: Int? = nil, totalOutputTokens: Int? = nil) {
        self.usedPercentage = usedPercentage; self.contextWindowSize = contextWindowSize
        self.totalInputTokens = totalInputTokens; self.totalOutputTokens = totalOutputTokens
    }
    enum CodingKeys: String, CodingKey {
        case usedPercentage = "used_percentage"; case contextWindowSize = "context_window_size"
        case totalInputTokens = "total_input_tokens"; case totalOutputTokens = "total_output_tokens"
    }
}
public struct RateLimitWindow: Codable, Sendable, Equatable {
    public var usedPercentage: Double?
    public var resetsAt: Int?   // unix epoch seconds
    public init(usedPercentage: Double? = nil, resetsAt: Int? = nil) { self.usedPercentage = usedPercentage; self.resetsAt = resetsAt }
    enum CodingKeys: String, CodingKey { case usedPercentage = "used_percentage"; case resetsAt = "resets_at" }
}
/// Pro/Max/Ultra only, after the first API response; each window is independently absent.
public struct StatuslineRateLimits: Codable, Sendable, Equatable {
    public var fiveHour: RateLimitWindow?
    public var sevenDay: RateLimitWindow?
    public var spendLimit: RateLimitWindow?
    public init(fiveHour: RateLimitWindow? = nil, sevenDay: RateLimitWindow? = nil, spendLimit: RateLimitWindow? = nil) {
        self.fiveHour = fiveHour; self.sevenDay = sevenDay; self.spendLimit = spendLimit
    }
    enum CodingKeys: String, CodingKey { case fiveHour = "five_hour"; case sevenDay = "seven_day"; case spendLimit = "spend_limit" }
}
/// Typed view of the statusline stdin JSON (read-only; the raw JSON travels as `JSONValue`).
public struct StatuslinePayload: Codable, Sendable, Equatable {
    public var sessionId: String
    public var transcriptPath: String?
    public var cwd: String?
    public var model: StatuslineModel?
    public var workspace: StatuslineWorkspace?
    public var cost: StatuslineCost?
    public var contextWindow: StatuslineContextWindow?
    public var rateLimits: StatuslineRateLimits?
    public init(sessionId: String, transcriptPath: String? = nil, cwd: String? = nil, model: StatuslineModel? = nil,
                workspace: StatuslineWorkspace? = nil, cost: StatuslineCost? = nil,
                contextWindow: StatuslineContextWindow? = nil, rateLimits: StatuslineRateLimits? = nil) {
        self.sessionId = sessionId; self.transcriptPath = transcriptPath; self.cwd = cwd; self.model = model
        self.workspace = workspace; self.cost = cost; self.contextWindow = contextWindow; self.rateLimits = rateLimits
    }
    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"; case transcriptPath = "transcript_path"; case cwd, model, workspace, cost
        case contextWindow = "context_window"; case rateLimits = "rate_limits"
    }
}

import Foundation

// Action DTOs (index 3.3), mirroring contracts/schema/actions.json.

public enum ClaudeDecision: String, Codable, Sendable, Equatable, CaseIterable {
    case allow
    case deny
    case allowSession
}

public enum InjectVia: String, Codable, Sendable, Equatable, CaseIterable {
    case terminal
    case clipboard
}

public enum InstallChangeKind: String, Codable, Sendable, Equatable, CaseIterable {
    case addHook
    case replaceStatusLine
    case keep
}

public enum MediaCommand: String, Codable, Sendable, Equatable, CaseIterable {
    case toggle
    case next
    case prev
    case shuffle
    case `repeat`
}

/// Error codes of index 3.3 (named ActionErrorCode so it cannot clash with LedgeCore.LedgeError.ErrorCode).
public enum ActionErrorCode: String, Codable, Sendable, Equatable, CaseIterable {
    case notFound
    case invalidState
    case denied
    case unavailable
    case unsupported
    case badRequest
    case `internal`
}

public struct SessionIdParams: Codable, Sendable, Equatable {
    public var sessionId: String
    public init(sessionId: String) {
        self.sessionId = sessionId
    }
}

public struct ServerKeyParams: Codable, Sendable, Equatable {
    public var key: String
    public init(key: String) {
        self.key = key
    }
}

public struct RepoPathParams: Codable, Sendable, Equatable {
    public var path: String
    public init(path: String) {
        self.path = path
    }
}

public struct PermissionsKindParams: Codable, Sendable, Equatable {
    public var kind: PermissionKind
    public init(kind: PermissionKind) {
        self.kind = kind
    }
}

public struct ClaudeDecideParams: Codable, Sendable, Equatable {
    public var approvalId: String
    public var decision: ClaudeDecision
    /// What to tell the agent along with a `deny`; at most 500 characters.
    public var note: String?
    public init(approvalId: String, decision: ClaudeDecision, note: String? = nil) {
        self.approvalId = approvalId
        self.decision = decision
        self.note = note
    }
}

/// Single line, at most 2000 chars. `force` = the user confirmed injecting into a busy session.
public struct ClaudeInjectParams: Codable, Sendable, Equatable {
    public var sessionId: String
    public var text: String
    public var force: Bool?
    public init(sessionId: String, text: String, force: Bool? = nil) {
        self.sessionId = sessionId
        self.text = text
        self.force = force
    }
}

/// `path` must be under Paths.captures or Paths.canvas.
public struct ClaudeInjectImageParams: Codable, Sendable, Equatable {
    public var sessionId: String
    public var path: String
    public var caption: String?
    public var force: Bool?
    public init(sessionId: String, path: String, caption: String? = nil, force: Bool? = nil) {
        self.sessionId = sessionId
        self.path = path
        self.caption = caption
        self.force = force
    }
}

public struct ClaudeInjectResult: Codable, Sendable, Equatable {
    public var via: InjectVia
    public init(via: InjectVia) {
        self.via = via
    }
}

public struct ClaudeNewSessionParams: Codable, Sendable, Equatable {
    public var dir: String
    public var managed: Bool
    public var prompt: String?
    public init(dir: String, managed: Bool, prompt: String? = nil) {
        self.dir = dir
        self.managed = managed
        self.prompt = prompt
    }
}

public struct ClaudeNewSessionResult: Codable, Sendable, Equatable {
    public var sessionId: String?
    public init(sessionId: String? = nil) {
        self.sessionId = sessionId
    }
}

public struct InstallChange: Codable, Sendable, Equatable {
    public var kind: InstallChangeKind
    public var event: String?
    public var detail: String
    public init(kind: InstallChangeKind, event: String? = nil, detail: String) {
        self.kind = kind
        self.event = event
        self.detail = detail
    }
}

public struct InstallPlan: Codable, Sendable, Equatable {
    public var previewId: String?
    public var settingsPath: String
    public var alreadyInstalled: Bool
    public var diff: String
    public var changes: [InstallChange]
    public var warnings: [String]
    public init(settingsPath: String, alreadyInstalled: Bool, diff: String, changes: [InstallChange], warnings: [String], previewId: String? = nil) {
        self.previewId = previewId
        self.settingsPath = settingsPath
        self.alreadyInstalled = alreadyInstalled
        self.diff = diff
        self.changes = changes
        self.warnings = warnings
    }
}

public struct ClaudeInstallParams: Codable, Sendable, Equatable {
    public var agent: AgentKind?
    public init(agent: AgentKind? = nil) {
        self.agent = agent
    }
}

public struct ClaudeInstallApplyParams: Codable, Sendable, Equatable {
    public var agent: AgentKind?
    public var previewId: String?
    public init(agent: AgentKind? = nil, previewId: String? = nil) {
        self.agent = agent
        self.previewId = previewId
    }
}

public struct ClaudeInstallApplyResult: Codable, Sendable, Equatable {
    public var backupPath: String
    public init(backupPath: String) {
        self.backupPath = backupPath
    }
}

public struct ProcTerminateParams: Codable, Sendable, Equatable {
    public var pid: Int
    public var startedAt: Int
    public var force: Bool
    public init(pid: Int, startedAt: Int, force: Bool) {
        self.pid = pid
        self.startedAt = startedAt
        self.force = force
    }
}

public struct ServerLogsResult: Codable, Sendable, Equatable {
    public var lines: [String]
    public init(lines: [String]) {
        self.lines = lines
    }
}

public struct RepoPushResult: Codable, Sendable, Equatable {
    public var output: String
    public init(output: String) {
        self.output = output
    }
}

public struct CalendarJoinParams: Codable, Sendable, Equatable {
    public var eventId: String
    public init(eventId: String) {
        self.eventId = eventId
    }
}

public struct RemindersToggleParams: Codable, Sendable, Equatable {
    public var id: String
    public var done: Bool
    public init(id: String, done: Bool) {
        self.id = id
        self.done = done
    }
}

public struct MediaCommandParams: Codable, Sendable, Equatable {
    public var cmd: MediaCommand
    public init(cmd: MediaCommand) {
        self.cmd = cmd
    }
}

public struct AudioSetVolumeParams: Codable, Sendable, Equatable {
    public var value: Double
    public init(value: Double) {
        self.value = value
    }
}

public struct AudioSetMutedParams: Codable, Sendable, Equatable {
    public var muted: Bool
    public init(muted: Bool) {
        self.muted = muted
    }
}

public struct AudioSetInputMutedParams: Codable, Sendable, Equatable {
    public var muted: Bool
    public init(muted: Bool) {
        self.muted = muted
    }
}

public struct AudioSetOutputParams: Codable, Sendable, Equatable {
    public var id: String
    public init(id: String) {
        self.id = id
    }
}

public struct DisplaySetBrightnessParams: Codable, Sendable, Equatable {
    public var value: Double
    public init(value: Double) {
        self.value = value
    }
}

public struct PowerKeepAwakeParams: Codable, Sendable, Equatable {
    public var on: Bool
    public init(on: Bool) {
        self.on = on
    }
}

public struct FocusSetParams: Codable, Sendable, Equatable {
    public var on: Bool
    public init(on: Bool) {
        self.on = on
    }
}

/// Fractions 0...1 of the target display.
public struct SnapRect: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public init(x: Double, y: Double, w: Double, h: Double) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }
}

public struct WindowsSnapParams: Codable, Sendable, Equatable {
    public var id: Int
    public var rect: SnapRect
    public init(id: Int, rect: SnapRect) {
        self.id = id
        self.rect = rect
    }
}

public struct AppLaunchParams: Codable, Sendable, Equatable {
    public var bundleId: String
    public init(bundleId: String) {
        self.bundleId = bundleId
    }
}

public struct CaptureScreenResult: Codable, Sendable, Equatable {
    public var path: String
    public var url: String
    public init(path: String, url: String) {
        self.path = path
        self.url = url
    }
}

public struct CaptureOcrResult: Codable, Sendable, Equatable {
    public var text: String
    public init(text: String) {
        self.text = text
    }
}

public struct DictateStopResult: Codable, Sendable, Equatable {
    public var text: String
    public init(text: String) {
        self.text = text
    }
}

public struct NoteSetParams: Codable, Sendable, Equatable {
    public var text: String
    public init(text: String) {
        self.text = text
    }
}

public struct TimerStartParams: Codable, Sendable, Equatable {
    public var durationSec: Int?
    public init(durationSec: Int? = nil) {
        self.durationSec = durationSec
    }
}

/// Loopback only.
public struct LanPairingStartParams: Codable, Sendable, Equatable {
    public var scope: DeviceScope
    public init(scope: DeviceScope) {
        self.scope = scope
    }
}

public struct LanPairingStartResult: Codable, Sendable, Equatable {
    public var code: String
    public var url: String
    public var expiresAt: Int
    public var qrAssetId: String
    public init(code: String, url: String, expiresAt: Int, qrAssetId: String) {
        self.code = code
        self.url = url
        self.expiresAt = expiresAt
        self.qrAssetId = qrAssetId
    }
}

public struct LanDeviceRevokeParams: Codable, Sendable, Equatable {
    public var id: String
    public init(id: String) {
        self.id = id
    }
}

public struct LanDeviceRenameParams: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct ClipboardCopyParams: Codable, Sendable, Equatable {
    public var id: String
    public init(id: String) {
        self.id = id
    }
}

public struct ClipboardCopyImageParams: Codable, Sendable, Equatable {
    public var pngBase64: String
    public init(pngBase64: String) {
        self.pngBase64 = pngBase64
    }
}

public struct CanvasSaveParams: Codable, Sendable, Equatable {
    public var pngBase64: String
    public init(pngBase64: String) {
        self.pngBase64 = pngBase64
    }
}

public struct CanvasSaveResult: Codable, Sendable, Equatable {
    public var path: String
    public init(path: String) {
        self.path = path
    }
}

public struct ModeApplyParams: Codable, Sendable, Equatable {
    public var id: String
    public init(id: String) {
        self.id = id
    }
}

public struct ModeApplyItem: Codable, Sendable, Equatable {
    public var action: String
    public var ok: Bool
    public var error: ActionErrorBody?
    public init(action: String, ok: Bool, error: ActionErrorBody? = nil) {
        self.action = action
        self.ok = ok
        self.error = error
    }
}

public struct ModeApplyResult: Codable, Sendable, Equatable {
    public var results: [ModeApplyItem]
    public init(results: [ModeApplyItem]) {
        self.results = results
    }
}

public struct ModesSetActiveParams: Codable, Sendable, Equatable {
    public var id: String?
    public init(id: String? = nil) {
        self.id = id
    }
}

public struct ActionErrorBody: Codable, Sendable, Equatable {
    public var code: ActionErrorCode
    public var message: String
    public init(code: ActionErrorCode, message: String) {
        self.code = code
        self.message = message
    }
}

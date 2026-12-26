import Foundation

// DTOs for each action live in ActionParams.swift; this file holds the wire envelopes and aliases.

public struct EmptyParams: Codable, Sendable, Equatable { public init() {} }
/// Result type of actions that return no data (`{ok:true}`).
public struct EmptyResult: Codable, Sendable, Equatable { public init() {} }

/// Marker for result types whose success response may omit `data` (only `claude.newSession`).
public protocol ActionResultOptionalData {}
extension ClaudeNewSessionResult: ActionResultOptionalData {}

/// `{ok:true}` for `EmptyResult`, `{ok:true,data}` otherwise. `ActionRouter` omits `data` when a
/// handler returns `{}`. Decoding rejects `ok:false`, rejects `data` on `EmptyResult`, and requires
/// `data` for every result type except those marked `ActionResultOptionalData`.
public struct ActionSuccess<R: Codable & Sendable>: Codable, Sendable {
    public var data: R?
    public init(data: R? = nil) { self.data = data }

    private static var hasNoResult: Bool { R.self == EmptyResult.self }
    private static var dataIsOptional: Bool { R.self is ActionResultOptionalData.Type }

    enum CodingKeys: String, CodingKey { case ok, data }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard try c.decode(Bool.self, forKey: .ok) else {
            throw DecodingError.dataCorruptedError(forKey: .ok, in: c, debugDescription: "ActionSuccess requires ok:true")
        }
        if Self.hasNoResult {
            if c.contains(.data) {
                throw DecodingError.dataCorruptedError(forKey: .data, in: c, debugDescription: "This action returns no data")
            }
            data = nil
        } else if Self.dataIsOptional {
            data = try c.decodeIfPresent(R.self, forKey: .data)
        } else {
            data = try c.decode(R.self, forKey: .data)
        }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(true, forKey: .ok)
        if Self.hasNoResult { return }
        if let data { try c.encode(data, forKey: .data) }
        else if !Self.dataIsOptional {
            throw EncodingError.invalidValue(self, .init(codingPath: encoder.codingPath, debugDescription: "data is required for this action"))
        }
    }
}
extension ActionSuccess: Equatable where R: Equatable {}

/// `{ok:false,error:{code,message}}`.
public struct ActionFailure: Codable, Sendable, Equatable {
    public var error: ActionErrorBody
    public init(error: ActionErrorBody) { self.error = error }
    public init(code: ActionErrorCode, message: String) { self.error = ActionErrorBody(code: code, message: message) }

    enum CodingKeys: String, CodingKey { case ok, error }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard try c.decode(Bool.self, forKey: .ok) == false else {
            throw DecodingError.dataCorruptedError(forKey: .ok, in: c, debugDescription: "ActionFailure requires ok:false")
        }
        error = try c.decode(ActionErrorBody.self, forKey: .error)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(false, forKey: .ok)
        try c.encode(error, forKey: .error)
    }
}

// Shared param shapes under their per-action names.
public typealias ClaudeInterruptParams = SessionIdParams
public typealias ClaudeFocusTerminalParams = SessionIdParams
public typealias ClaudeInstallPreviewParams = ClaudeInstallParams
public typealias ClaudeInstallUninstallParams = ClaudeInstallParams
public typealias ServerOpenParams = ServerKeyParams
public typealias ServerStopParams = ServerKeyParams
public typealias ServerRestartParams = ServerKeyParams
public typealias ServerLogsParams = ServerKeyParams
public typealias RepoOpenParams = RepoPathParams
public typealias RepoPushParams = RepoPathParams
public typealias DisplaySleepParams = EmptyParams
public typealias PowerLockParams = EmptyParams
public typealias PowerSleepParams = EmptyParams
public typealias CaptureScreenParams = EmptyParams
public typealias CaptureOcrParams = EmptyParams
public typealias DictateStartParams = EmptyParams
public typealias DictateStopParams = EmptyParams
public typealias TimerPauseParams = EmptyParams
public typealias TimerResetParams = TimerStartParams
public typealias LanPairingCancelParams = EmptyParams
public typealias LanHttpsEnableParams = EmptyParams
public typealias LanHttpsDisableParams = EmptyParams
public typealias LanHttpsShareParams = EmptyParams
public typealias PermissionsRequestParams = PermissionsKindParams
public typealias PermissionsOpenSettingsParams = PermissionsKindParams
/// `layout.set` carries the full layout value (`settings.set` has its own strict type in Settings.swift).
public typealias LayoutSetParams = LayoutSlice

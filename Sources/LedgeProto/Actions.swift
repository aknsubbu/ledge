import Foundation

// DTOs for each action live in ActionParams.swift; this file holds the wire envelopes and aliases.

public struct EmptyParams: Codable, Sendable, Equatable { public init() {} }
/// Result type of actions that return no data (`{ok:true}`).
public struct EmptyResult: Codable, Sendable, Equatable { public init() {} }

/// `{ok:true,data?}`. Decoding rejects `ok:false`.
public struct ActionSuccess<R: Codable & Sendable>: Codable, Sendable {
    public var data: R?
    public init(data: R? = nil) { self.data = data }

    enum CodingKeys: String, CodingKey { case ok, data }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard try c.decode(Bool.self, forKey: .ok) else {
            throw DecodingError.dataCorruptedError(forKey: .ok, in: c, debugDescription: "ActionSuccess requires ok:true")
        }
        data = try c.decodeIfPresent(R.self, forKey: .data)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(true, forKey: .ok)
        try c.encodeIfPresent(data, forKey: .data)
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
public typealias ClaudeInstallPreviewParams = EmptyParams
public typealias ClaudeInstallApplyParams = EmptyParams
public typealias ClaudeInstallUninstallParams = EmptyParams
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
public typealias TimerResetParams = EmptyParams
public typealias LanPairingCancelParams = EmptyParams
public typealias PermissionsRequestParams = PermissionsKindParams
public typealias PermissionsOpenSettingsParams = PermissionsKindParams
/// `layout.set` / `settings.set` carry the full slice value.
public typealias LayoutSetParams = LayoutSlice
public typealias SettingsSetParams = SettingsSlice

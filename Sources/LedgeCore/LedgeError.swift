import Foundation
import LedgeProto

/// Error codes of index 3.3. `LedgeProto` calls the same enum `ActionErrorCode`.
public typealias ErrorCode = ActionErrorCode

/// Thrown by services (`LedgeService.handle`) and mapped to `{ok:false,error:{code,message}}` by `ActionRouter`.
/// `message` is shown to the user and may be logged: never put tool input, commands or prompts in it.
public struct LedgeError: Error, Sendable, Equatable {
    public var code: ErrorCode
    public var message: String
    public init(code: ErrorCode, message: String) {
        self.code = code
        self.message = message
    }
}

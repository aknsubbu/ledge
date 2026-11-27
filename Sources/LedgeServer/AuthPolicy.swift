import Foundation
import LedgeProto
import LedgeCore

// FROZEN after T0.3 (index 2.2). L1 adds `PairedDeviceAuth`; it does not edit this file.

/// Who is calling. Set by the auth middleware from `AuthPolicy.authorize`.
public enum Principal: Sendable, Equatable {
    case loopback
    case device(id: String, scope: DeviceScope)
}

public enum AuthDecision: Sendable, Equatable {
    case allow(Principal)
    /// Answered with `status` and `{ok:false,error:{code,message}}`.
    case deny(status: Int, code: String)
    /// Answered with 429 and a `Retry-After` header.
    case rateLimited(retryAfter: Int)
}

/// What a policy may look at. `headers` are keyed by lower-cased name.
public struct RequestInfo: Sendable {
    public var method: String
    /// Raw (still percent-encoded) path without the query string.
    public var path: String
    public var headers: [String: String]
    /// Remote IP address of the connection, if known.
    public var peer: String?
    /// Local port the connection was accepted on (the listener's real port, also when bound to 0).
    public var localPort: Int
    /// Registers a closure that runs when this request's SSE stream ends (client left, revoked, listener removed).
    /// Has no effect on requests that do not become streams.
    public var onStreamClose: @Sendable (_ handler: @escaping @Sendable () -> Void) -> Void

    public init(
        method: String, path: String, headers: [String: String], peer: String? = nil, localPort: Int,
        onStreamClose: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { _ in }
    ) {
        self.method = method
        self.path = path
        self.headers = headers
        self.peer = peer
        self.localPort = localPort
        self.onStreamClose = onStreamClose
    }
}

public protocol AuthPolicy: Sendable {
    /// Runs for EVERY request (static files included) before routing.
    func authorize(_ req: RequestInfo) -> AuthDecision
    /// Applied to every slice in `GET /api/snapshot` and every SSE `slice` event.
    func filter(sliceName: String, _ env: AnySliceEnvelope, principal: Principal) -> AnySliceEnvelope
    /// Checked before an action is routed; `false` answers 403 `denied` and no service is called.
    func allows(action: String, principal: Principal) -> Bool
}

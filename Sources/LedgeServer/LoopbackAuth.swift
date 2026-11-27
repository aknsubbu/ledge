import Foundation
import LedgeProto
import LedgeCore

/// Policy of the always-on `127.0.0.1` listener (index Global Constraints, "Bind & auth").
/// Order of checks: Host (DNS rebinding), Origin (CSRF), `X-Ledge: 1` on POST, then the token on `/api/*`.
public struct LoopbackAuth: AuthPolicy {
    public static let cookieName = "ledge_token"
    private let token: String

    public init(token: String) { self.token = token }

    public func authorize(_ req: RequestInfo) -> AuthDecision {
        let host = "127.0.0.1:\(req.localPort)"
        guard req.headers["host"] == host else { return .deny(status: 403, code: "forbidden") }
        if let origin = req.headers["origin"], origin != "http://\(host)" { return .deny(status: 403, code: "forbidden") }
        if req.method == "POST", req.headers["x-ledge"] != "1" { return .deny(status: 403, code: "forbidden") }
        guard req.path == "/api" || req.path.hasPrefix("/api/") else { return .allow(.loopback) }

        let presented: String?
        if req.method == "POST", req.path == "/api/session" {
            // The only endpoint that takes the bearer header (index 3.7); it trades it for the cookie.
            presented = req.headers["authorization"].flatMap { $0.hasPrefix("Bearer ") ? String($0.dropFirst(7)) : nil }
        } else {
            presented = parseCookie(req.headers["cookie"], name: Self.cookieName)
        }
        guard let presented, constantTimeEquals(presented, token) else { return .deny(status: 401, code: "unauthorized") }
        return .allow(.loopback)
    }

    /// Tells the UI it runs in the Mac window: `appinfo.client = {kind:"window"}`.
    public func filter(sliceName: String, _ env: AnySliceEnvelope, principal: Principal) -> AnySliceEnvelope {
        guard sliceName == "appinfo", var object = env.data?.objectValue else { return env }
        object["client"] = .object(["kind": .string(ClientKind.window.rawValue)])
        var out = env
        out.data = .object(object)
        return out
    }

    public func allows(action: String, principal: Principal) -> Bool { principal == .loopback }
}

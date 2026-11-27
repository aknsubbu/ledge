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

/// Pre-routing request checks shared by every listener (the auth middleware applies them before any policy runs).
public enum RequestGuard {
    /// `nil` when the raw path is acceptable, otherwise the reason it is refused (answered 400).
    /// Refused: empty or relative paths, `//`, `.` and `..` segments, backslash, NUL and other control characters,
    /// malformed `%` escapes, and `%` escapes of `/` `.` `\` `%` or NUL. Rejecting these removes every way two
    /// parsers (this one, Hummingbird's router, the static file lookup) could read the same path differently.
    public static func rejectionReason(rawPath path: String) -> String? {
        guard path.hasPrefix("/") else { return "path is not absolute" }
        if path.utf8.contains(where: { $0 < 0x20 || $0 == 0x7F }) { return "control character in path" }
        if path.contains("\\") { return "backslash in path" }
        if path.contains("//") { return "empty path segment" }
        for segment in path.split(separator: "/", omittingEmptySubsequences: true) {
            if segment == "." || segment == ".." { return "dot segment in path" }
            let bytes = Array(segment.utf8)
            var i = 0
            while i < bytes.count {
                if bytes[i] == 0x25 {
                    guard let value = hexByte(bytes, at: i + 1) else { return "malformed percent escape" }
                    if [0x2F, 0x2E, 0x5C, 0x25].contains(value) || value < 0x20 || value == 0x7F { return "encoded separator or control character" }
                    i += 3
                } else {
                    i += 1
                }
            }
        }
        return nil
    }

    /// The only paths served without a token: `/`, `/index.html`, `/favicon.ico` and `/assets/<file>` (one segment,
    /// `[A-Za-z0-9._-]`, not starting with a dot: the Vite build output). Exact match on the raw path; everything else
    /// needs the token. Policies call this for GET/HEAD only.
    public static func isPublicStaticPath(_ path: String) -> Bool {
        if path == "/" || path == "/index.html" || path == "/favicon.ico" { return true }
        guard path.hasPrefix("/assets/") else { return false }
        let name = path.dropFirst("/assets/".count)
        return !name.isEmpty && !name.hasPrefix(".") && name.utf8.allSatisfy {
            ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2E || $0 == 0x5F || $0 == 0x2D
        }
    }

    private static func hexByte(_ bytes: [UInt8], at i: Int) -> UInt8? {
        guard i + 1 < bytes.count else { return nil }
        func nibble(_ b: UInt8) -> UInt8? {
            switch b {
            case 0x30...0x39: return b - 0x30
            case 0x41...0x46: return b - 0x41 + 10
            case 0x61...0x66: return b - 0x61 + 10
            default: return nil
            }
        }
        guard let hi = nibble(bytes[i]), let lo = nibble(bytes[i + 1]) else { return nil }
        return hi << 4 | lo
    }
}

/// Auth decisions are made on the normalised path and DENY BY DEFAULT: a request is allowed without credentials
/// only when `RequestGuard.isPublicStaticPath` says so (GET/HEAD); every other path, known or not, needs the
/// listener's credential. The middleware first applies `RequestGuard.rejectionReason` (400) to every request of
/// every listener, so a policy never sees an ambiguous path.
public protocol AuthPolicy: Sendable {
    /// Runs for EVERY request (static files included) before routing.
    func authorize(_ req: RequestInfo) -> AuthDecision
    /// Applied to every slice in `GET /api/snapshot` and every SSE `slice` event.
    func filter(sliceName: String, _ env: AnySliceEnvelope, principal: Principal) -> AnySliceEnvelope
    /// Checked before an action is routed; `false` answers 403 `denied` and no service is called.
    func allows(action: String, principal: Principal) -> Bool
}

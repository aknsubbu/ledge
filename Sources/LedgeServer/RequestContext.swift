import Foundation
import Hummingbird
import NIOCore
import LedgeProto
import LedgeCore

/// Handlers registered through `RequestInfo.onStreamClose`; fired once when the request's SSE stream ends.
final class StreamCloseHooks: @unchecked Sendable {
    private let lock = NSLock()
    private var handlers: [@Sendable () -> Void] = []
    func add(_ handler: @escaping @Sendable () -> Void) { lock.withLock { handlers.append(handler) } }
    func fire() {
        let all = lock.withLock { () -> [@Sendable () -> Void] in let h = handlers; handlers = []; return h }
        for h in all { h() }
    }
}

/// Request context shared by every listener's route table.
public struct LedgeRequestContext: RequestContext {
    public var coreContext: CoreRequestContextStorage
    public let channel: any Channel
    var principal: Principal = .loopback
    let streamHooks = StreamCloseHooks()

    public init(source: ApplicationRequestContextSource) {
        self.coreContext = .init(source: source)
        self.channel = source.channel
    }
}

func jsonError(status: HTTPResponse.Status, code: String, message: String, extra: HTTPFields = [:]) -> Response {
    var headers = extra
    headers[.contentType] = "application/json"
    // `code` may be a transport-level code (`unauthorized`, `forbidden`) that is not an ActionErrorCode, so the
    // `ActionFailure` shape is written by hand.
    let body = Data("{\"ok\":false,\"error\":{\"code\":\(jsonString(code)),\"message\":\(jsonString(message))}}".utf8)
    return Response(status: status, headers: headers, body: .init(byteBuffer: ByteBuffer(data: body)))
}

private func jsonString(_ s: String) -> String {
    (try? String(data: JSONEncoder().encode(s), encoding: .utf8)) ?? "\"\""
}

/// Carries a request policy into composite actions routed through the Hub. Calls made directly by
/// the application have no HTTP policy and are trusted.
public enum RequestActionAuthorization {
    @TaskLocal public static var check: (@Sendable (String) -> Bool)?

    public static func allows(_ action: String) -> Bool { check?(action) ?? true }
}

/// Runs the listener's `AuthPolicy` before every route and stores the resulting principal in the context.
struct AuthMiddleware: RouterMiddleware {
    let policy: any AuthPolicy
    let logger: LedgeLogging

    func handle(_ request: Request, context: LedgeRequestContext, next: (Request, LedgeRequestContext) async throws -> Response) async throws -> Response {
        // Before any policy or route: refuse paths that two parsers could read differently (RequestGuard).
        if let reason = RequestGuard.rejectionReason(rawPath: request.uri.path) {
            logger.log(.debug, "refused request path: \(reason)")
            return jsonError(status: .badRequest, code: "badRequest", message: "invalid path")
        }
        var headers: [String: String] = [:]
        for field in request.headers { headers[field.name.canonicalName] = field.value }
        // HTTP/1 `Host` is surfaced by NIOHTTPTypes as the `:authority` pseudo header, not as a regular field.
        if let authority = request.head.authority { headers["host"] = authority }
        let hooks = context.streamHooks
        let info = RequestInfo(
            method: request.method.rawValue,
            path: request.uri.path,
            headers: headers,
            peer: context.channel.remoteAddress?.ipAddress,
            localPort: context.channel.localAddress?.port ?? 0,
            onStreamClose: { hooks.add($0) }
        )
        switch policy.authorize(info) {
        case .allow(let principal):
            var ctx = context
            ctx.principal = principal
            return try await RequestActionAuthorization.$check.withValue({ action in
                policy.allows(action: action, principal: principal)
            }) {
                try await next(request, ctx)
            }
        case .deny(let status, let code):
            // An unpaired browser opening the app goes to the pairing form. An iOS Home Screen app has its own
            // cookie jar and no address bar, so a bare 401 on `/` would leave it no way to pair. Loopback
            // listeners serve `/` without a credential and never get here.
            if status == 401, request.method == .get, request.uri.path == "/" {
                return Response(status: .seeOther, headers: [.location: "/pair"])
            }
            return jsonError(status: .init(code: status), code: code, message: "request refused")
        case .rateLimited(let retryAfter):
            return jsonError(status: .tooManyRequests, code: "rateLimited", message: "too many requests", extra: [.retryAfter: String(retryAfter)])
        }
    }
}

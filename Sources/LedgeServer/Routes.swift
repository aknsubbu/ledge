import Foundation
import Hummingbird
import NIOCore
import LedgeProto
import LedgeCore

// FROZEN after T0.3 (index 2.2): the one route table mounted on every UI listener.

public struct RouteEnvironment: Sendable {
    public var hub: Hub
    public var actions: ActionRouter
    public var policy: any AuthPolicy
    /// Loopback token for `POST /api/session`; `nil` on listeners that do not exchange tokens.
    public var token: String?
    public var uiDir: URL?
    public var clock: LedgeClock
    public var listenerId: String
    let streams: StreamRegistry
    let logger: LedgeLogging

    init(hub: Hub, policy: any AuthPolicy, token: String?, uiDir: URL?, clock: LedgeClock, listenerId: String, streams: StreamRegistry, logger: LedgeLogging = NullLogger()) {
        self.logger = logger
        self.hub = hub
        self.actions = ActionRouter(hub: hub)
        self.policy = policy
        self.token = token
        self.uiDir = uiDir
        self.clock = clock
        self.listenerId = listenerId
        self.streams = streams
    }
}

/// Request body limit for actions (`canvas.save` sends a PNG as base64).
let maxActionBodyBytes = 16 * 1024 * 1024

private func isSafeId(_ s: Substring) -> Bool {
    !s.isEmpty && s != "." && s != ".." && s.utf8.allSatisfy {
        ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2E || $0 == 0x5F || $0 == 0x2D
    }
}

private func jsonResponse(_ data: Data, status: HTTPResponse.Status = .ok) -> Response {
    Response(status: status, headers: [.contentType: "application/json"], body: .init(byteBuffer: ByteBuffer(data: data)))
}

func mountRoutes(on router: Router<LedgeRequestContext>, env: RouteEnvironment) {
    router.add(middleware: AuthMiddleware(policy: env.policy, logger: env.logger))
    let files = StaticFiles(root: env.uiDir)

    router.post("api/session") { request, _ -> Response in
        guard let token = env.token else { return jsonError(status: .notFound, code: "notFound", message: "not available") }
        // Checked here as well as in the policy: this handler must never mint a cookie for a request that
        // reached it without the bearer, whatever policy is mounted.
        guard let presented = LoopbackAuth.bearer(request.headers[.authorization]), constantTimeEquals(presented, token) else {
            return jsonError(status: .unauthorized, code: "unauthorized", message: "bearer token required")
        }
        return Response(status: .noContent, headers: [.setCookie: "\(LoopbackAuth.cookieName)=\(token); HttpOnly; SameSite=Strict; Path=/"])
    }

    router.get("api/snapshot") { _, context -> Response in
        var slices: [String: AnySliceEnvelope] = [:]
        for (name, envelope) in await env.hub.snapshot() {
            slices[name] = env.policy.filter(sliceName: name, envelope, principal: context.principal)
        }
        return jsonResponse(try JSONEncoder().encode(Snapshot(slices: slices)))
    }

    router.get("api/events") { request, context -> Response in
        await sseResponse(request: request, context: context, env: env)
    }

    router.get("api/assets/:kind/:id") { request, _ -> Response in
        // Parse the raw path ourselves: an id with an encoded slash or dots must never reach a provider.
        let parts = request.uri.path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 5, isSafeId(parts[3]), isSafeId(parts[4]),
              let asset = await env.hub.asset(kind: String(parts[3]), id: String(parts[4])) else {
            return jsonError(status: .notFound, code: "notFound", message: "no such asset")
        }
        return Response(
            status: .ok,
            headers: [.contentType: asset.contentType, .cacheControl: "private, no-cache", .xContentTypeOptions: "nosniff"],
            body: .init(byteBuffer: ByteBuffer(data: asset.bytes))
        )
    }

    router.post("api/actions/:name") { request, context -> Response in
        let parts = request.uri.path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 4, isSafeId(parts[3]) else {
            return jsonError(status: .notFound, code: "notFound", message: "unknown action")
        }
        let action = String(parts[3])
        guard env.policy.allows(action: action, principal: context.principal) else {
            return jsonError(status: .forbidden, code: "denied", message: "not allowed")
        }
        let body = try await request.body.collect(upTo: maxActionBodyBytes)   // larger: 413
        let result = await env.actions.respond(action: action, body: Data(buffer: body))
        return jsonResponse(result.body, status: .init(code: result.status))
    }

    let staticHandler: @Sendable (Request, LedgeRequestContext) async throws -> Response = { request, _ in
        let path = request.uri.path
        if path == "/api" || path.hasPrefix("/api/") {
            return jsonError(status: .notFound, code: "notFound", message: "no such route")
        }
        return files.response(forRawPath: path) ?? jsonError(status: .notFound, code: "notFound", message: "not found")
    }
    router.get("/", use: staticHandler)
    router.get("**", use: staticHandler)
}

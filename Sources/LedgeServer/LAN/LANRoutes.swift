import Foundation
import Hummingbird
import NIOCore
import LedgeProto
import LedgeCore

/// Extra routes mounted on LAN listeners (`GET /pair`, `POST /lan/pair`). Never added to `Routes.swift`.
enum LANRoutes {
    private struct PairRequestBody: Decodable {
        var code: String
        var deviceName: String?
    }

    static func mount(
        on router: Router<LedgeRequestContext>,
        uiDir: URL?,
        pairing: PairingManager,
        tls: Bool,
        policy: LANPolicy = .current,
        onPaired: (@Sendable () async -> Void)? = nil,
        onOfferChanged: (@Sendable () async -> Void)? = nil
    ) {
        let files = StaticFiles(root: uiDir)

        router.get("pair") { _, _ -> Response in
            files.response(forRawPath: "/index.html")
                ?? jsonError(status: .notFound, code: "notFound", message: "not found")
        }

        router.post("lan/pair") { request, context -> Response in
            let bodyBuffer = try await request.body.collect(upTo: 64 * 1024)
            let bodyData = Data(buffer: bodyBuffer)
            guard let decoded = try? JSONDecoder().decode(PairRequestBody.self, from: bodyData) else {
                return jsonError(status: .badRequest, code: "badRequest", message: "invalid request body")
            }

            let peer = context.channel.remoteAddress?.ipAddress ?? "unknown"
            let deviceName = decoded.deviceName ?? "Device"
            let wantsBearer = request.headers.first(where: { $0.name.canonicalName == "x-ledge-bearer" })?.value == "1"

            do {
                let (device, token) = try await pairing.redeem(code: decoded.code, ip: peer, deviceName: deviceName, overHTTPS: tls)
                await onPaired?()

                var cookie = "\(PairedDeviceAuth.cookieName(tls: tls))=\(token); HttpOnly; SameSite=Lax; Path=/; Max-Age=31536000"
                if tls { cookie += "; Secure" }

                var payload: [String: JSONValue] = [
                    "deviceId": .string(device.id),
                    "scope": .string(device.scope.rawValue)
                ]
                if policy.acceptBearerDeviceToken && wantsBearer {
                    payload["token"] = .string(token)
                }

                let responseObj: JSONValue = .object([
                    "ok": .bool(true),
                    "data": .object(payload)
                ])
                let jsonData = (try? JSONEncoder().encode(responseObj)) ?? Data("{\"ok\":true}".utf8)
                var headers = HTTPFields()
                headers[.contentType] = "application/json"
                headers[.setCookie] = cookie
                return Response(status: .ok, headers: headers, body: .init(byteBuffer: ByteBuffer(data: jsonData)))
            } catch PairingError.lockedOut(let retryAfter) {
                return jsonError(
                    status: .tooManyRequests,
                    code: "rateLimited",
                    message: "too many attempts",
                    extra: [.retryAfter: String(retryAfter)]
                )
            } catch {
                await onOfferChanged?()
                return jsonError(status: .forbidden, code: "denied", message: "invalid or expired code")
            }
        }
    }
}

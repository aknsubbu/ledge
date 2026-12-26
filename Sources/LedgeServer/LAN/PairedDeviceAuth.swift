import Foundation
import LedgeProto
import LedgeCore

/// Auth policy for LAN listeners: Host allow-list, same-origin check, `X-Ledge: 1` on POST (and Bearer),
/// paired-device cookie/token verification, scope + loopback-only + blockedActions enforcement,
/// per-device 20/s rate limit, and LAN slice redaction.
public struct PairedDeviceAuth: AuthPolicy {
    /// HTTPS has its own name: a browser will not let an `http` page replace a `Secure` cookie, so with one name
    /// an iPad could not sign in again after HTTPS was turned off.
    public static func cookieName(tls: Bool) -> String { tls ? "__Host-ledge_device" : "ledge_device" }

    private final class RateLimiter: @unchecked Sendable {
        private let lock = NSLock()
        private var history: [String: [Date]] = [:]

        func checkAndRecord(deviceId: String, now: Date, limit: Int = 20) -> Bool {
            lock.withLock {
                let cutoff = now.addingTimeInterval(-1.0)
                var stamps = (history[deviceId] ?? []).filter { $0 > cutoff }
                guard stamps.count < limit else {
                    history[deviceId] = stamps
                    return false
                }
                stamps.append(now)
                history[deviceId] = stamps
                return true
            }
        }
    }

    private let devices: DeviceStore
    private let hosts: HostAllowList
    private let clock: LedgeClock
    private let tls: Bool
    private let policy: LANPolicy
    private let blockedActions: @Sendable () -> Set<String>
    private let rateLimiter = RateLimiter()

    public init(
        devices: DeviceStore,
        hosts: HostAllowList,
        clock: LedgeClock,
        tls: Bool,
        policy: LANPolicy = .current,
        blockedActions: @escaping @Sendable () -> Set<String> = { [] }
    ) {
        self.devices = devices
        self.hosts = hosts
        self.clock = clock
        self.tls = tls
        self.policy = policy
        self.blockedActions = blockedActions
    }

    public func authorize(_ req: RequestInfo) -> AuthDecision {
        guard let host = req.headers["host"], hosts.allows(host) else {
            return .deny(status: 403, code: "forbidden")
        }

        let scheme = tls ? "https" : "http"
        if let origin = req.headers["origin"], origin.lowercased() != "\(scheme)://\(host.lowercased())" {
            return .deny(status: 403, code: "forbidden")
        }

        if req.method == "POST", req.headers["x-ledge"] != "1" {
            return .deny(status: 403, code: "forbidden")
        }

        if isPublicPairingRequest(method: req.method, path: req.path) {
            return .allow(.device(id: "__unpaired__", scope: .view))
        }

        var presented = parseCookie(req.headers["cookie"], name: Self.cookieName(tls: tls))
        if presented == nil, policy.acceptBearerDeviceToken,
           let bearer = LoopbackAuth.bearer(req.headers["authorization"]) {
            guard req.headers["x-ledge"] == "1" else {
                return .deny(status: 403, code: "forbidden")
            }
            presented = bearer
        }

        guard let token = presented, let device = devices.lookup(token: token, overHTTPS: tls) else {
            return .deny(status: 401, code: "unauthorized")
        }

        if let peer = req.peer {
            devices.touch(id: device.id, ip: peer)
        }

        if req.path == "/api/assets/qr" || req.path.hasPrefix("/api/assets/qr/") {
            return .deny(status: 403, code: "denied")
        }

        // A screen grab's name is just the date and time, so it can be guessed; only a device that may take one reads it.
        if device.scope != .control, req.path.hasPrefix("/api/assets/capture/") {
            return .deny(status: 403, code: "denied")
        }

        let principal = Principal.device(id: device.id, scope: device.scope)

        if req.method == "POST", req.path.hasPrefix("/api/actions/") {
            let rest = req.path.dropFirst("/api/actions/".count)
            if !rest.isEmpty, !rest.contains("/") {
                let action = String(rest)
                guard allows(action: action, principal: principal) else {
                    return .deny(status: 403, code: "denied")
                }
                guard rateLimiter.checkAndRecord(deviceId: device.id, now: clock.now()) else {
                    return .rateLimited(retryAfter: 1)
                }
            }
        }

        return .allow(principal)
    }

    public func filter(sliceName: String, _ env: AnySliceEnvelope, principal: Principal) -> AnySliceEnvelope {
        LANRedaction.filter(sliceName: sliceName, env, principal: principal)
    }

    public func allows(action: String, principal: Principal) -> Bool {
        switch principal {
        case .loopback:
            return true
        case .device(let id, let scope):
            guard id != "__unpaired__", scope == .control else { return false }
            if Self.isLoopbackOnly(action) { return false }
            if blockedActions().contains(action) { return false }
            return true
        }
    }

    static func isLoopbackOnly(_ action: String) -> Bool {
        if action == "settings.set" { return true }
        if action == "claude.install" || action.hasPrefix("claude.install.") { return true }
        if action == "permissions" || action.hasPrefix("permissions.") { return true }
        if action == "lan" || action.hasPrefix("lan.") { return true }
        return false
    }

    private func isPublicPairingRequest(method: String, path: String) -> Bool {
        if method == "POST", path == "/lan/pair" { return true }
        guard method == "GET" || method == "HEAD" else { return false }
        if path == "/pair" || path == "/manifest.webmanifest" || path == "/apple-touch-icon.png" || path == "/favicon.ico" {
            return true
        }
        if path.hasPrefix("/assets/") {
            return isSafeSingleSegment(path.dropFirst("/assets/".count))
        }
        if path.hasPrefix("/icons/") {
            return isSafeSingleSegment(path.dropFirst("/icons/".count))
        }
        return false
    }

    private func isSafeSingleSegment(_ name: Substring) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && name.utf8.allSatisfy {
            ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A)
            || $0 == 0x2E || $0 == 0x5F || $0 == 0x2D
        }
    }
}

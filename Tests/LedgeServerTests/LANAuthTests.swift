import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeServer

@Suite(.serialized) struct LANAuthTests {
    private final class RecordingService: LedgeService, @unchecked Sendable {
        let name = "recording"
        private let lock = NSLock()
        private var _calls: [(action: String, params: Data)] = []
        var calls: [(action: String, params: Data)] { lock.withLock { _calls } }
        func start(hub: Hub) async {}
        func stop() async {}
        func handle(action: String, params: Data) async throws -> Data? {
            lock.withLock { _calls.append((action, params)) }
            return Data("{}".utf8)
        }
    }

    private final class AddressBox: @unchecked Sendable {
        let lock = NSLock()
        private var _addresses: [String]
        private var _hostnames: [String]
        private var _blockedActions: Set<String>
        init(addresses: [String], hostnames: [String] = [], blockedActions: Set<String> = []) {
            _addresses = addresses
            _hostnames = hostnames
            _blockedActions = blockedActions
        }
        var addresses: [String] { get { lock.withLock { _addresses } } set { lock.withLock { _addresses = newValue } } }
        var hostnames: [String] { get { lock.withLock { _hostnames } } set { lock.withLock { _hostnames = newValue } } }
        var blockedActions: Set<String> { get { lock.withLock { _blockedActions } } set { lock.withLock { _blockedActions = newValue } } }
    }

    private struct Harness {
        let hub: Hub
        let registry: ListenerRegistry
        let port: Int
        let hostHeader: String
        let store: DeviceStore
        let pairing: PairingManager
        let service: RecordingService
        let clock: ManualClock
        let controlToken: String
        let viewToken: String
        let box: AddressBox

        static func with(
            tls: Bool = false,
            policy: LANPolicy = .current,
            addresses: [String] = ["192.168.1.20"],
            hostnames: [String] = [],
            blockedActions: Set<String> = [],
            _ body: (Harness) async throws -> Void
        ) async throws {
            let parent = try makeTempDir("lanauth")
            let ui = parent.appendingPathComponent("ui")
            try FileManager.default.createDirectory(at: ui, withIntermediateDirectories: true)
            try Data("<html>pair-ui</html>".utf8).write(to: ui.appendingPathComponent("index.html"))
            try Data("{\"name\":\"Ledge\"}".utf8).write(to: ui.appendingPathComponent("manifest.webmanifest"))
            try Data("icon".utf8).write(to: ui.appendingPathComponent("apple-touch-icon.png"))
            let assetsDir = ui.appendingPathComponent("assets")
            try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
            try Data("console.log(1);".utf8).write(to: assetsDir.appendingPathComponent("app.js"))

            let clock = ManualClock()
            let hub = Hub(paths: try makeTestPaths(), clock: clock)
            let svc = RecordingService()
            await hub.setServices([svc])
            await hub.registerAsset(kind: "artwork") { id in
                id == "cover1" ? AssetData(bytes: Data([1, 2, 3]), contentType: "image/png") : nil
            }
            await hub.registerAsset(kind: "capture") { _ in AssetData(bytes: Data([1, 2, 3]), contentType: "image/png") }
            await hub.registerAsset(kind: "qr") { id in
                id == "qr1" ? AssetData(bytes: Data([0x89, 0x50, 0x4E, 0x47]), contentType: "image/png") : nil
            }

            let store = DeviceStore(file: parent.appendingPathComponent("devices.json"), clock: clock, onRevoke: { _ in })
            let (_, controlToken) = try store.add(name: "Control iPad", scope: .control, overHTTPS: tls)
            let (_, viewToken) = try store.add(name: "View iPad", scope: .view, overHTTPS: tls)
            let pairing = PairingManager(clock: clock, devices: store, failureFloor: .zero)

            let box = AddressBox(addresses: addresses, hostnames: hostnames, blockedActions: blockedActions)
            let freePort = try reserveLoopbackPort()
            let strictAllowList = HostAllowList(port: freePort, addresses: { box.addresses }, hostnames: { box.hostnames })
            let auth = PairedDeviceAuth(devices: store, hosts: strictAllowList, clock: clock, tls: tls, policy: policy, blockedActions: { box.blockedActions })
            let registry = ListenerRegistry(hub: hub, token: nil, uiDir: ui, clock: clock, logger: NullLogger())
            let boundPort = try await registry.add(ListenerSpec(
                id: "lan-test",
                bind: .hostname("127.0.0.1", port: freePort),
                auth: auth,
                extraRoutes: { router in
                    LANRoutes.mount(on: router, uiDir: ui, pairing: pairing, tls: tls, policy: policy)
                }
            ))
            let primaryHost = "\(addresses[0]):\(boundPort)"
            let h = Harness(
                hub: hub, registry: registry, port: boundPort, hostHeader: primaryHost,
                store: store, pairing: pairing, service: svc, clock: clock,
                controlToken: controlToken, viewToken: viewToken, box: box
            )
            do {
                try await body(h)
                await registry.removeAll()
            } catch {
                await registry.removeAll()
                throw error
            }
        }
    }

    @Test func testUnpairedApiIs401() async throws {
        try await Harness.with { h in
            let r1 = try await httpRequest(port: h.port, path: "/api/snapshot", host: h.hostHeader)
            #expect(r1.status == 401)
            // A Home Screen app has its own empty cookie jar and no address bar: `/` must lead to pairing.
            let r2 = try await httpRequest(port: h.port, path: "/", host: h.hostHeader)
            #expect(r2.status == 303)
            #expect(r2.headers["location"] == "/pair")
            let r3 = try await httpRequest(port: h.port, path: "/api/snapshot", host: h.hostHeader, headers: ["Cookie": "ledge_device=wrong"])
            #expect(r3.status == 401)
        }
    }

    @Test func testGetPairAndPostLanPairAllowedUnpaired() async throws {
        try await Harness.with { h in
            let pairGet = try await httpRequest(port: h.port, path: "/pair", host: h.hostHeader)
            #expect(pairGet.status == 200)
            #expect(pairGet.text.contains("pair-ui"))

            let manifest = try await httpRequest(port: h.port, path: "/manifest.webmanifest", host: h.hostHeader)
            #expect(manifest.status == 200)
            let asset = try await httpRequest(port: h.port, path: "/assets/app.js", host: h.hostHeader)
            #expect(asset.status == 200)
            let icon = try await httpRequest(port: h.port, path: "/apple-touch-icon.png", host: h.hostHeader)
            #expect(icon.status == 200)

            let offer = await h.pairing.start(scope: .control)
            let body = Data("{\"code\":\"\(offer.code)\",\"deviceName\":\"My iPad\"}".utf8)
            let pairPost = try await httpRequest(
                port: h.port, method: "POST", path: "/lan/pair", host: h.hostHeader,
                headers: ["X-Ledge": "1", "Content-Type": "application/json"], body: body
            )
            #expect(pairPost.status == 200)
            #expect(pairPost.headers["set-cookie"]?.contains("ledge_device=") == true)
            #expect(pairPost.headers["set-cookie"]?.contains("SameSite=Lax") == true)
        }
    }

    @Test func testWrongHostEvilExample403() async throws {
        try await Harness.with { h in
            let r = try await httpRequest(
                port: h.port, path: "/api/snapshot", host: "evil.example:\(h.port)",
                headers: ["Cookie": "ledge_device=\(h.controlToken)"]
            )
            #expect(r.status == 403)
        }
    }

    @Test func testRebindingHost127_0_0_1_403() async throws {
        try await Harness.with { h in
            let r = try await httpRequest(
                port: h.port, path: "/api/snapshot", host: "127.0.0.1:\(h.port)",
                headers: ["Cookie": "ledge_device=\(h.controlToken)"]
            )
            #expect(r.status == 403)
        }
    }

    @Test func testForeignOrigin403() async throws {
        try await Harness.with { h in
            let r = try await httpRequest(
                port: h.port, path: "/api/snapshot", host: h.hostHeader,
                headers: ["Cookie": "ledge_device=\(h.controlToken)", "Origin": "http://evil.example"]
            )
            #expect(r.status == 403)
        }
    }

    @Test func testSameOriginAccepted() async throws {
        try await Harness.with { h in
            let r = try await httpRequest(
                port: h.port, path: "/api/snapshot", host: h.hostHeader,
                headers: ["Cookie": "ledge_device=\(h.controlToken)", "Origin": "http://\(h.hostHeader)"]
            )
            #expect(r.status == 200)
        }
    }

    @Test func testPostWithoutXLedge403() async throws {
        try await Harness.with { h in
            let r = try await httpRequest(
                port: h.port, method: "POST", path: "/api/actions/timer.start", host: h.hostHeader,
                headers: ["Cookie": "ledge_device=\(h.controlToken)"], body: Data("{}".utf8)
            )
            #expect(r.status == 403)
        }
    }

    @Test func testViewScopePostClaudeDecide403Denied() async throws {
        try await Harness.with { h in
            let r = try await httpRequest(
                port: h.port, method: "POST", path: "/api/actions/claude.decide", host: h.hostHeader,
                headers: ["Cookie": "ledge_device=\(h.viewToken)", "X-Ledge": "1"],
                body: Data("{\"approvalId\":\"a1\",\"decision\":\"allow\"}".utf8)
            )
            #expect(r.status == 403)
            #expect((r.json?["error"] as? [String: Any])?["code"] as? String == "denied")
            #expect(h.service.calls.isEmpty)
        }
    }

    @Test func testViewScopeCanGetSnapshotEventsAssets() async throws {
        try await Harness.with { h in
            let snap = try await httpRequest(
                port: h.port, path: "/api/snapshot", host: h.hostHeader,
                headers: ["Cookie": "ledge_device=\(h.viewToken)"]
            )
            #expect(snap.status == 200)

            let asset = try await httpRequest(
                port: h.port, path: "/api/assets/artwork/cover1", host: h.hostHeader,
                headers: ["Cookie": "ledge_device=\(h.viewToken)"]
            )
            #expect(asset.status == 200)

            let sse = try openRequest(
                port: h.port, path: "/api/events", host: h.hostHeader,
                headers: ["Cookie": "ledge_device=\(h.viewToken)"]
            )
            let hello = await sse.read(until: ": connected", timeout: 3)
            #expect(hello != nil)
            withExtendedLifetime(sse) {}
        }
    }

    @Test func testControlScopeLoopbackOnlySet403() async throws {
        try await Harness.with { h in
            let loopbackOnly = [
                "settings.set",
                "claude.install.apply",
                "claude.install.uninstall",
                "permissions.request",
                "permissions.openSettings",
                "lan.pairing.start",
                "lan.device.revoke",
                "lan.https.enable",
                "lan.https.disable",
                "lan.https.share"
            ]
            for action in loopbackOnly {
                let r = try await httpRequest(
                    port: h.port, method: "POST", path: "/api/actions/\(action)", host: h.hostHeader,
                    headers: ["Cookie": "ledge_device=\(h.controlToken)", "X-Ledge": "1"],
                    body: Data("{}".utf8)
                )
                #expect(r.status == 403, "\(action) should be 403")
                #expect((r.json?["error"] as? [String: Any])?["code"] as? String == "denied")
            }
            #expect(h.service.calls.isEmpty)
        }
    }

    @Test func testControlScopeBlockedActions403() async throws {
        try await Harness.with(blockedActions: ["proc.terminate", "repo.push"]) { h in
            let blocked = try await httpRequest(
                port: h.port, method: "POST", path: "/api/actions/proc.terminate", host: h.hostHeader,
                headers: ["Cookie": "ledge_device=\(h.controlToken)", "X-Ledge": "1"],
                body: Data("{\"pid\":123,\"startedAt\":1,\"force\":false}".utf8)
            )
            #expect(blocked.status == 403)
            #expect((blocked.json?["error"] as? [String: Any])?["code"] as? String == "denied")
            #expect(h.service.calls.isEmpty)
        }
    }

    @Test func testCanvasCopyNeedsControlScope() async throws {
        try await Harness.with { h in
            func copy(_ token: String) async throws -> Int {
                try await httpRequest(
                    port: h.port, method: "POST", path: "/api/actions/clipboard.copyImage", host: h.hostHeader,
                    headers: ["Cookie": "ledge_device=\(token)", "X-Ledge": "1"],
                    body: Data(#"{"pngBase64":"iVBORw0KGgo="}"#.utf8)
                ).status
            }
            let asViewer = try await copy(h.viewToken)
            #expect(asViewer == 403)
            #expect(h.service.calls.isEmpty)
            let asController = try await copy(h.controlToken)
            #expect(asController == 200)
            #expect(h.service.calls.count == 1)
        }
    }

    @Test func testControlClaudeDecideForwarded() async throws {
        try await Harness.with { h in
            let params = Data("{\"approvalId\":\"ap-1\",\"decision\":\"allow\"}".utf8)
            let r = try await httpRequest(
                port: h.port, method: "POST", path: "/api/actions/claude.decide", host: h.hostHeader,
                headers: ["Cookie": "ledge_device=\(h.controlToken)", "X-Ledge": "1"],
                body: params
            )
            #expect(r.status == 200)
            #expect(h.service.calls.count == 1)
            #expect(h.service.calls[0].action == "claude.decide")
            #expect(h.service.calls[0].params == params)
        }
    }

    @Test func testControlTimerStartAllowed() async throws {
        try await Harness.with { h in
            let r = try await httpRequest(
                port: h.port, method: "POST", path: "/api/actions/timer.start", host: h.hostHeader,
                headers: ["Cookie": "ledge_device=\(h.controlToken)", "X-Ledge": "1"],
                body: Data("{\"durationSec\":60}".utf8)
            )
            #expect(r.status == 200)
            #expect(h.service.calls.first?.action == "timer.start")
        }
    }

    @Test func testRateLimit21stActionIn1sIs429() async throws {
        try await Harness.with { h in
            let headers = ["Cookie": "ledge_device=\(h.controlToken)", "X-Ledge": "1"]

            for _ in 0..<25 {
                let g = try await httpRequest(port: h.port, path: "/api/snapshot", host: h.hostHeader, headers: headers)
                #expect(g.status == 200)
            }

            for i in 0..<20 {
                let r = try await httpRequest(
                    port: h.port, method: "POST", path: "/api/actions/note.set", host: h.hostHeader,
                    headers: headers, body: Data("{\"text\":\"\(i)\"}".utf8)
                )
                #expect(r.status == 200, "call \(i) should pass")
            }

            let r21 = try await httpRequest(
                port: h.port, method: "POST", path: "/api/actions/note.set", host: h.hostHeader,
                headers: headers, body: Data("{\"text\":\"21\"}".utf8)
            )
            #expect(r21.status == 429)
            #expect(r21.headers["retry-after"] != nil)

            h.clock.advance(by: .seconds(1))
            let after = try await httpRequest(
                port: h.port, method: "POST", path: "/api/actions/note.set", host: h.hostHeader,
                headers: headers, body: Data("{\"text\":\"after\"}".utf8)
            )
            #expect(after.status == 200)
        }
    }

    /// A screen grab's name is just the date and time, and a View-only device cannot take one.
    @Test func testScreenGrabsNeedControl() async throws {
        try await Harness.with { h in
            for (token, expected) in [(h.viewToken, 403), (h.controlToken, 200)] {
                let r = try await httpRequest(
                    port: h.port, path: "/api/assets/capture/20261226-120000.png", host: h.hostHeader,
                    headers: ["Cookie": "ledge_device=\(token)"]
                )
                #expect(r.status == expected)
            }
        }
    }

    /// The grab and QR rules match the path as written. This holds while the router does not decode escapes either.
    @Test func testEscapedPathsDoNotReachGrabsOrPairingQR() async throws {
        try await Harness.with { h in
            for (path, token) in [
                ("/%61pi/assets/capture/20261226-120000.png", h.viewToken),
                ("/api/%61ssets/capture/20261226-120000.png", h.viewToken),
                ("//api/assets/capture/20261226-120000.png", h.viewToken),
                ("/%61pi/assets/qr/qr1", h.controlToken),
                ("/api/%61ssets/qr/qr1", h.viewToken),
            ] {
                let r = try await httpRequest(
                    port: h.port, path: path, host: h.hostHeader, headers: ["Cookie": "ledge_device=\(token)"]
                )
                #expect(r.status != 200, "\(path) returned \(r.status)")
            }
        }
    }

    @Test func testQRAssetDenied403() async throws {
        try await Harness.with { h in
            let r = try await httpRequest(
                port: h.port, path: "/api/assets/qr/qr1", host: h.hostHeader,
                headers: ["Cookie": "ledge_device=\(h.controlToken)"]
            )
            #expect(r.status == 403)
        }
    }

    @Test func testBearerIgnoredWhenPolicyOff() async throws {
        try await Harness.with(policy: LANPolicy(pairingHost: .hostnameThenIP, acceptBearerDeviceToken: false)) { h in
            let r = try await httpRequest(
                port: h.port, path: "/api/snapshot", host: h.hostHeader,
                headers: ["Authorization": "Bearer \(h.controlToken)", "X-Ledge": "1"]
            )
            #expect(r.status == 401)
        }
    }

    @Test func testBearerAcceptedWithXLedgeWhenPolicyOn() async throws {
        try await Harness.with(policy: LANPolicy(pairingHost: .hostnameThenIP, acceptBearerDeviceToken: true)) { h in
            let r = try await httpRequest(
                port: h.port, path: "/api/snapshot", host: h.hostHeader,
                headers: ["Authorization": "Bearer \(h.controlToken)", "X-Ledge": "1"]
            )
            #expect(r.status == 200)
        }
    }

    @Test func testBearerWithoutXLedge403() async throws {
        try await Harness.with(policy: LANPolicy(pairingHost: .hostnameThenIP, acceptBearerDeviceToken: true)) { h in
            let r = try await httpRequest(
                port: h.port, path: "/api/snapshot", host: h.hostHeader,
                headers: ["Authorization": "Bearer \(h.controlToken)"]
            )
            #expect(r.status == 403)
        }
    }

    @Test func testSecureCookieOnlyWhenTLS() async throws {
        try await Harness.with(tls: false) { hPlain in
            let offer1 = await hPlain.pairing.start(scope: .control)
            let r1 = try await httpRequest(
                port: hPlain.port, method: "POST", path: "/lan/pair", host: hPlain.hostHeader,
                headers: ["X-Ledge": "1"], body: Data("{\"code\":\"\(offer1.code)\",\"deviceName\":\"A\"}".utf8)
            )
            #expect(r1.status == 200)
            #expect(r1.headers["set-cookie"]?.contains("Secure") == false)
        }

        try await Harness.with(tls: true) { hTls in
            let offer2 = await hTls.pairing.start(scope: .control)
            let r2 = try await httpRequest(
                port: hTls.port, method: "POST", path: "/lan/pair", host: hTls.hostHeader,
                headers: ["X-Ledge": "1", "Origin": "https://\(hTls.hostHeader)"],
                body: Data("{\"code\":\"\(offer2.code)\",\"deviceName\":\"B\"}".utf8)
            )
            #expect(r2.status == 200)
            #expect(r2.headers["set-cookie"]?.contains("; Secure") == true)
        }
    }

    /// A browser will not let an `http` page replace a `Secure` cookie of the same name. With one name for both,
    /// an iPad could pair after HTTPS was turned off and still never be signed in.
    @Test func testHTTPSHasItsOwnCookie() async throws {
        try await Harness.with(tls: true) { h in
            let offer = await h.pairing.start(scope: .control)
            let paired = try await httpRequest(
                port: h.port, method: "POST", path: "/lan/pair", host: h.hostHeader,
                headers: ["X-Ledge": "1", "Origin": "https://\(h.hostHeader)"],
                body: Data("{\"code\":\"\(offer.code)\",\"deviceName\":\"B\"}".utf8)
            )
            #expect(paired.headers["set-cookie"]?.hasPrefix("__Host-ledge_device=") == true)

            let own = try await httpRequest(port: h.port, path: "/api/snapshot", host: h.hostHeader, headers: ["Cookie": "__Host-ledge_device=\(h.controlToken)"])
            #expect(own.status == 200)
            let plain = try await httpRequest(port: h.port, path: "/api/snapshot", host: h.hostHeader, headers: ["Cookie": "ledge_device=\(h.controlToken)"])
            #expect(plain.status == 401)
        }

        try await Harness.with(tls: false) { h in
            let secure = try await httpRequest(port: h.port, path: "/api/snapshot", host: h.hostHeader, headers: ["Cookie": "__Host-ledge_device=\(h.controlToken)"])
            #expect(secure.status == 401)
        }
    }

    /// A sign-in that crossed the network in the clear can be copied, so HTTPS refuses it under any name.
    @Test func testASignInMadeOverHTTPIsRefusedOverHTTPS() async throws {
        try await Harness.with(tls: true) { h in
            let (_, copied) = try h.store.add(name: "Paired over HTTP", scope: .control)
            let replayed = try await httpRequest(port: h.port, path: "/api/snapshot", host: h.hostHeader, headers: ["Cookie": "__Host-ledge_device=\(copied)"])
            #expect(replayed.status == 401)

            let offer = await h.pairing.start(scope: .control)
            let paired = try await httpRequest(
                port: h.port, method: "POST", path: "/lan/pair", host: h.hostHeader,
                headers: ["X-Ledge": "1", "Origin": "https://\(h.hostHeader)"],
                body: Data("{\"code\":\"\(offer.code)\",\"deviceName\":\"B\"}".utf8)
            )
            let cookie = try #require(paired.headers["set-cookie"]?.split(separator: ";").first.map(String.init))
            let own = try await httpRequest(port: h.port, path: "/api/snapshot", host: h.hostHeader, headers: ["Cookie": cookie])
            #expect(own.status == 200)
        }
    }

    @Test func testHostAllowListFollowsInterfaceChanges() async throws {
        try await Harness.with(addresses: ["192.168.1.20"]) { h in
            let newHost = "10.0.0.5:\(h.port)"
            let r1 = try await httpRequest(port: h.port, path: "/api/snapshot", host: newHost, headers: ["Cookie": "ledge_device=\(h.controlToken)"])
            #expect(r1.status == 403)

            h.box.addresses = ["192.168.1.20", "10.0.0.5"]
            let r2 = try await httpRequest(port: h.port, path: "/api/snapshot", host: newHost, headers: ["Cookie": "ledge_device=\(h.controlToken)"])
            #expect(r2.status == 200)
        }
    }

    @Test func testHostnameDotLocalAndConfiguredHostnamesAccepted() {
        let allow = HostAllowList(
            port: 47822,
            addresses: { ["192.168.1.20", "fd12:3456::1"] },
            hostnames: { ["ledge-mac.local", "macbook.tail123.ts.net"] }
        )
        #expect(allow.allows("192.168.1.20:47822"))
        #expect(allow.allows("[fd12:3456::1]:47822"))
        #expect(allow.allows("ledge-mac.local:47822"))
        #expect(allow.allows("Ledge-Mac.local:47822"))
        #expect(allow.allows("macbook.tail123.ts.net:47822"))
        #expect(!allow.allows("ledge-mac.local"))
        #expect(!allow.allows("192.168.1.20:9999"))
        #expect(!allow.allows("127.0.0.1:47822"))
    }
}

private enum LANTestPortAllocator {
    private static let lock = NSLock()
    private static var used: Set<Int> = []

    static func reserve() throws -> Int {
        for _ in 0..<20 {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { throw POSIXError(.EIO) }
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = 0
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            let rc = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            var out = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            if rc == 0 {
                _ = withUnsafeMutablePointer(to: &out) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        getsockname(fd, $0, &len)
                    }
                }
            }
            Darwin.close(fd)
            guard rc == 0 else { throw POSIXError(.EADDRINUSE) }
            let port = Int(UInt16(bigEndian: out.sin_port))
            let inserted = lock.withLock { used.insert(port).inserted }
            if inserted { return port }
        }
        throw POSIXError(.EADDRINUSE)
    }
}

func reserveLoopbackPort() throws -> Int {
    try LANTestPortAllocator.reserve()
}

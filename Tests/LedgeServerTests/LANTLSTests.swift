import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeServer

@Suite struct LANTLSTests {
    private final class FakeRegistry: ListenerManaging, @unchecked Sendable {
        private let lock = NSLock()
        var addedSpecs: [ListenerSpec] = []
        @discardableResult
        func add(_ s: ListenerSpec) async throws -> Int {
            lock.withLock { addedSpecs.append(s) }
            return 47822
        }
        func remove(_ id: String) async {}
        func closeStreams(where match: @Sendable (Principal) -> Bool) async {}
        func revokeStreams(deviceId: String) async {}
    }

    private struct FakeInterfaces: InterfaceEnumerating {
        let list: [LANInterface]
        init(_ list: [LANInterface]) { self.list = list }
        func current() -> [LANInterface] { list }
    }

    private struct FakePath: PathMonitoring {
        func changes() -> AsyncStream<Void> { AsyncStream { _ in } }
    }

    private static func fixtureURL(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/tls/\(name)")
    }

    @Test func testUnreadableTLSPathsRefuseToStart() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)])
        let hub = Hub(paths: try makeTestPaths(), clock: ManualClock())
        var s = SettingsSlice.defaults
        s.ui.mode = .network
        s.lan.tls = LanTLS(certPath: "/nonexistent/cert.pem", keyPath: "/nonexistent/key.pem")
        await hub.updateSettings(s)

        let svc = LANService(registry: reg, interfaces: ifaces, path: FakePath(), clock: ManualClock(), hostname: { "ledge-mac" })
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }

        #expect(reg.addedSpecs.isEmpty)
        let env = try #require(await hub.snapshot()["lan"])
        #expect(env.status == .unavailable)
        #expect(env.message == "TLS certificate unreadable")
    }

    @Test func testValidTLSBuildsHTTPSSpecAndUrls() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)])
        let hub = Hub(paths: try makeTestPaths(), clock: ManualClock())
        let cert = Self.fixtureURL("cert.pem").path
        let key = Self.fixtureURL("key.pem").path
        var s = SettingsSlice.defaults
        s.ui.mode = .network
        s.lan.tls = LanTLS(certPath: cert, keyPath: key)
        await hub.updateSettings(s)

        let svc = LANService(registry: reg, interfaces: ifaces, path: FakePath(), clock: ManualClock(), hostname: { "ledge-mac" })
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }

        #expect(reg.addedSpecs.count == 1)
        #expect(reg.addedSpecs[0].tls == TLSConfig(certPath: cert, keyPath: key))

        let env = try #require(await hub.snapshot()["lan"])
        let decoded = try JSONDecoder().decode(SliceEnvelope<LanSlice>.self, from: JSONEncoder().encode(env))
        #expect(decoded.status == .ok)
        #expect(decoded.data?.tls == true)
        let urls = try #require(decoded.data?.urls)
        #expect(!urls.isEmpty)
        #expect(urls.allSatisfy { $0.hasPrefix("https://") })
    }

    @Test func testHTTPSHandshakeOnLoopback() async throws {
        final class TrustAllDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
            func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
                if let trust = challenge.protectionSpace.serverTrust {
                    return (.useCredential, URLCredential(trust: trust))
                }
                return (.performDefaultHandling, nil)
            }
        }

        let dir = try makeTempDir("tls-loop")
        let ui = dir.appendingPathComponent("ui")
        try FileManager.default.createDirectory(at: ui, withIntermediateDirectories: true)
        try Data("<html>pair-tls</html>".utf8).write(to: ui.appendingPathComponent("index.html"))

        let clock = SystemClock()
        let hub = Hub(paths: try makeTestPaths(), clock: clock)
        let store = DeviceStore(file: dir.appendingPathComponent("devices.json"), clock: clock, onRevoke: { _ in })
        let pairing = PairingManager(clock: clock, devices: store, failureFloor: .zero)

        let port = try reserveLoopbackPort()

        let allow = HostAllowList(port: port, addresses: { ["127.0.0.1"] }, hostnames: { [] })
        let auth = PairedDeviceAuth(devices: store, hosts: allow, clock: clock, tls: true)
        let registry = ListenerRegistry(hub: hub, token: nil, uiDir: ui, clock: clock, logger: NullLogger())
        let session = URLSession(configuration: .ephemeral, delegate: TrustAllDelegate(), delegateQueue: nil)
        do {
            let boundPort = try await registry.add(ListenerSpec(
                id: "lan-tls",
                bind: .hostname("127.0.0.1", port: port),
                auth: auth,
                extraRoutes: { router in
                    LANRoutes.mount(on: router, uiDir: ui, pairing: pairing, tls: true, policy: .current)
                },
                tls: TLSConfig(certPath: Self.fixtureURL("cert.pem").path, keyPath: Self.fixtureURL("key.pem").path)
            ))

            let url = URL(string: "https://127.0.0.1:\(boundPort)/pair")!
            let (data, resp) = try await session.data(from: url)
            let http = try #require(resp as? HTTPURLResponse)
            #expect(http.statusCode == 200)
            #expect(String(decoding: data, as: UTF8.self).contains("pair-tls"))
            session.invalidateAndCancel()
            await registry.removeAll()
        } catch {
            session.invalidateAndCancel()
            await registry.removeAll()
            throw error
        }
    }
}

import Foundation
import Security
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeServer

/// Whether Apple's trust engine, the one the iPad uses, accepts `certificate` for `host` with only `authority` trusted.
private func accepts(_ certificate: Data, authority: Data, host: String) -> Bool {
    guard let leaf = SecCertificateCreateWithData(nil, certificate as CFData),
          let root = SecCertificateCreateWithData(nil, authority as CFData) else { return false }
    var trust: SecTrust?
    SecTrustCreateWithCertificates([leaf] as CFArray, SecPolicyCreateSSL(true, host as CFString), &trust)
    guard let trust else { return false }
    SecTrustSetAnchorCertificates(trust, [root] as CFArray)
    SecTrustSetAnchorCertificatesOnly(trust, true)
    SecTrustSetNetworkFetchAllowed(trust, false)
    return SecTrustEvaluateWithError(trust, nil)
}

@Suite struct LocalCertificateTests {
    private let now = Date()

    private func make() throws -> LocalCertificate {
        try LocalCertificate.make(names: ["ledge-mac.local", "extra.home.arpa"], addresses: ["192.168.1.20", "fd00::5"], macName: "ledge-mac", now: now)
    }

    @Test func testAppleAcceptsItForEveryNameAndAddress() throws {
        let made = try make()
        for host in ["ledge-mac.local", "extra.home.arpa", "192.168.1.20", "fd00::5"] {
            #expect(accepts(made.certificateDER, authority: made.authorityDER, host: host), "\(host)")
        }
    }

    @Test func testItIsNotAcceptedForAnyOtherHostOrWithoutItsAuthority() throws {
        let made = try make()
        #expect(!accepts(made.certificateDER, authority: made.authorityDER, host: "example.com"))
        #expect(!accepts(made.certificateDER, authority: made.authorityDER, host: "192.168.1.99"))
        #expect(!accepts(made.certificateDER, authority: try make().authorityDER, host: "ledge-mac.local"))
    }

    @Test func testItExpiresWithinWhatAppleAllows() throws {
        let made = try make()
        #expect(made.notAfter > now.addingTimeInterval(800 * 86_400))
        #expect(made.notAfter.timeIntervalSince(now) < 825 * 86_400)
    }

    @Test func testStoreKeepsNoAuthorityKey() throws {
        let store = HTTPSStore(directory: try makeTempDir("https").appendingPathComponent("tls"))
        #expect(store.paths == nil)
        try store.create(names: ["ledge-mac.local"], addresses: ["192.168.1.20"], macName: "ledge-mac", now: now)

        let files = try FileManager.default.contentsOfDirectory(atPath: store.directory.path).sorted()
        #expect(files == ["Ledge.mobileconfig", "server.crt", "server.key"])
        let mode = try FileManager.default.attributesOfItem(atPath: store.key.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(store.paths == LanTLS(certPath: store.certificate.path, keyPath: store.key.path))
        let info = try #require(store.info())
        #expect(info.name == "ledge-mac.local")
        #expect(info.expiresAt > Int(now.timeIntervalSince1970) + 800 * 86_400)

        store.remove()
        #expect(store.paths == nil)
        #expect(!FileManager.default.fileExists(atPath: store.key.path))
    }

    /// What the iPad installs: a profile holding the authority that signed the certificate the server presents.
    @Test func testProfileCarriesTheAuthority() throws {
        let store = HTTPSStore(directory: try makeTempDir("https").appendingPathComponent("tls"))
        try store.create(names: ["ledge-mac.local"], addresses: [], macName: "ledge-mac", now: now)

        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: store.profile), format: nil)
        let profile = try #require(plist as? [String: Any])
        #expect(profile["PayloadType"] as? String == "Configuration")
        let payload = try #require((profile["PayloadContent"] as? [[String: Any]])?.first)
        #expect(payload["PayloadType"] as? String == "com.apple.security.root")
        let authority = try #require(payload["PayloadContent"] as? Data)

        let pem = try String(contentsOf: store.certificate, encoding: .utf8)
        let body = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        let leaf = try #require(Data(base64Encoded: body))
        #expect(accepts(leaf, authority: authority, host: "ledge-mac.local"))
    }
}

@Suite struct LANHTTPSServiceTests {
    private final class Registry: ListenerManaging, @unchecked Sendable {
        private let lock = NSLock()
        private var _specs: [ListenerSpec] = []
        var last: ListenerSpec? { lock.withLock { _specs.last } }
        @discardableResult
        func add(_ spec: ListenerSpec) async throws -> Int {
            lock.withLock { _specs.append(spec) }
            return 47822
        }
        func remove(_ id: String) async {}
        func closeStreams(where match: @Sendable (Principal) -> Bool) async {}
        func revokeStreams(deviceId: String) async {}
    }

    private struct Interfaces: InterfaceEnumerating {
        func current() -> [LANInterface] { [LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)] }
    }

    private struct Paths_: PathMonitoring {
        func changes() -> AsyncStream<Void> { AsyncStream { _ in } }
    }

    private final class Shared: @unchecked Sendable {
        private let lock = NSLock()
        private var _urls: [URL] = []
        var urls: [URL] { lock.withLock { _urls } }
        func add(_ url: URL) { lock.withLock { _urls.append(url) } }
    }

    private struct Rig {
        let hub: Hub
        let service: LANService
        let registry = Registry()
        let shared = Shared()
        let appSupport: URL

        init(manualTLS: LanTLS? = nil, airDropFails: Bool = false) async throws {
            let paths = try makeTestPaths()
            appSupport = paths.appSupport
            hub = Hub(paths: paths, clock: ManualClock())
            var settings = SettingsSlice.defaults
            settings.ui.mode = .network
            settings.lan.tls = manualTLS
            await hub.updateSettings(settings)
            let shared = self.shared
            service = LANService(
                registry: registry, interfaces: Interfaces(), path: Paths_(), clock: SystemClock(),
                hostname: { "ledge-mac" }, failureFloor: .zero,
                share: { url in
                    if airDropFails { throw LedgeError(code: .unavailable, message: "no AirDrop") }
                    shared.add(url)
                }
            )
            await service.start(hub: hub)
        }

        func run(_ action: String) async throws {
            _ = try await service.handle(action: action, params: Data("{}".utf8))
        }

        func slice() async throws -> LanSlice {
            let envelope = try #require(await hub.snapshot()["lan"])
            let decoded = try JSONDecoder().decode(SliceEnvelope<LanSlice>.self, from: JSONEncoder().encode(envelope))
            return try #require(decoded.data)
        }

        func pairDevice() async throws {
            let result = try #require(try await service.handle(action: "lan.pairing.start", params: Data(#"{"scope":"control"}"#.utf8)))
            let offer = try JSONDecoder().decode(LanPairingStartResult.self, from: result)
            _ = try await service.redeemForTesting(code: offer.code, ip: "192.168.1.30", deviceName: "iPad")
        }
    }

    @Test func testTurningItOnServesHTTPSAndSignsDevicesOut() async throws {
        let rig = try await Rig()
        defer { Task { await rig.service.stop() } }
        try await rig.pairDevice()
        #expect(try await rig.slice().devices?.count == 1)
        #expect(rig.registry.last?.tls == nil)

        try await rig.run("lan.https.enable")

        let slice = try await rig.slice()
        #expect(slice.tls == true)
        #expect(slice.certificate?.name == "ledge-mac.local")
        #expect(slice.devices?.isEmpty == true)
        // Only the name: an address can change, and the certificate cannot be given a new one.
        #expect(slice.urls == ["https://ledge-mac.local:47822"])
        #expect(rig.registry.last?.tls?.certPath.hasSuffix("/tls/server.crt") == true)

        let offer = try #require(try await rig.service.handle(action: "lan.pairing.start", params: Data(#"{"scope":"control"}"#.utf8)))
        #expect(try JSONDecoder().decode(LanPairingStartResult.self, from: offer).url.hasPrefix("https://ledge-mac.local:47822/pair?c="))
    }

    @Test func testTurningItOffGoesBackToHTTP() async throws {
        let rig = try await Rig()
        defer { Task { await rig.service.stop() } }
        try await rig.run("lan.https.enable")
        try await rig.pairDevice()

        try await rig.run("lan.https.disable")

        let slice = try await rig.slice()
        #expect(slice.tls == false)
        #expect(slice.certificate == nil)
        #expect(slice.devices?.isEmpty == true)
        #expect(slice.urls == ["http://ledge-mac.local:47822", "http://192.168.1.20:47822"])
        #expect(rig.registry.last?.tls == nil)
    }

    /// Signing devices out has to be saved first; a switch that cannot do that must not be left half done.
    @Test func testASwitchThatCannotBeSavedChangesNothing() async throws {
        let rig = try await Rig()
        defer { Task { await rig.service.stop() } }
        try await rig.pairDevice()
        // The certificate can still be written; the list of devices cannot.
        let files = FileManager.default
        try files.createDirectory(at: rig.appSupport.appendingPathComponent("tls"), withIntermediateDirectories: true)
        func lock(_ mode: Int) throws { try files.setAttributes([.posixPermissions: mode], ofItemAtPath: rig.appSupport.path) }
        defer { try? lock(0o700) }

        try lock(0o500)
        await #expect(throws: (any Error).self) { try await rig.run("lan.https.enable") }
        try lock(0o700)
        var slice = try await rig.slice()
        #expect(slice.tls == false)
        #expect(slice.certificate == nil)
        #expect(slice.devices?.count == 1)

        try await rig.run("lan.https.enable")
        try await rig.pairDevice()
        try lock(0o500)
        await #expect(throws: (any Error).self) { try await rig.run("lan.https.disable") }
        try lock(0o700)
        slice = try await rig.slice()
        #expect(slice.tls == true)
        #expect(slice.certificate != nil)
        #expect(slice.devices?.count == 1)
    }

    @Test func testAirDropFailingIsReported() async throws {
        let rig = try await Rig(airDropFails: true)
        defer { Task { await rig.service.stop() } }
        try await rig.run("lan.https.enable")

        await #expect(throws: LedgeError.self) { try await rig.run("lan.https.share") }
    }

    @Test func testSharingSendsTheProfileAndNeedsHTTPSOn() async throws {
        let rig = try await Rig()
        defer { Task { await rig.service.stop() } }
        await #expect(throws: LedgeError.self) { try await rig.run("lan.https.share") }

        try await rig.run("lan.https.enable")
        try await rig.run("lan.https.share")

        #expect(rig.shared.urls.map(\.lastPathComponent) == ["Ledge.mobileconfig"])
        await #expect(throws: LedgeError.self) { try await rig.run("lan.https.enable") }
    }

    @Test func testYourOwnCertificateIsLeftAlone() async throws {
        let tls = Self.fixture("cert.pem"), key = Self.fixture("key.pem")
        let rig = try await Rig(manualTLS: LanTLS(certPath: tls, keyPath: key))
        defer { Task { await rig.service.stop() } }

        await #expect(throws: LedgeError.self) { try await rig.run("lan.https.enable") }
        #expect(rig.registry.last?.tls == TLSConfig(certPath: tls, keyPath: key))
        #expect(try await rig.slice().certificate == nil)
    }

    private static func fixture(_ name: String) -> String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/tls/\(name)").path
    }
}

/// The real listener loads the files Ledge wrote, and Apple's TLS accepts it with only Ledge's authority trusted.
@Suite struct LANHTTPSHandshakeTests {
    private final class TrustOnly: NSObject, URLSessionDelegate, @unchecked Sendable {
        let authority: SecCertificate
        init(_ authority: SecCertificate) { self.authority = authority }

        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            guard let trust = challenge.protectionSpace.serverTrust else { return (.performDefaultHandling, nil) }
            SecTrustSetAnchorCertificates(trust, [authority] as CFArray)
            SecTrustSetAnchorCertificatesOnly(trust, true)
            guard SecTrustEvaluateWithError(trust, nil) else { return (.cancelAuthenticationChallenge, nil) }
            return (.useCredential, URLCredential(trust: trust))
        }
    }

    @Test func testHandshakeWithTheMadeCertificate() async throws {
        let store = HTTPSStore(directory: try makeTempDir("https").appendingPathComponent("tls"))
        try store.create(names: ["ledge-mac.local"], addresses: ["127.0.0.1"], macName: "ledge-mac", now: Date())
        let paths = try #require(store.paths)
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: store.profile), format: nil)
        let payload = try #require(((plist as? [String: Any])?["PayloadContent"] as? [[String: Any]])?.first)
        let der = try #require(payload["PayloadContent"] as? Data)
        let authority = try #require(SecCertificateCreateWithData(nil, der as CFData))

        let registry = ListenerRegistry(hub: Hub(paths: try makeTestPaths(), clock: ManualClock()), token: nil, uiDir: nil)
        let port = try await registry.add(ListenerSpec(
            id: "https-test", bind: .hostname("127.0.0.1", port: 0), auth: LoopbackAuth(token: "t"),
            tls: TLSConfig(certPath: paths.certPath, keyPath: paths.keyPath)
        ))
        defer { Task { await registry.remove("https-test") } }

        let session = URLSession(configuration: .ephemeral, delegate: TrustOnly(authority), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (_, response) = try await session.data(from: try #require(URL(string: "https://127.0.0.1:\(port)/api/snapshot")))
        // 401 is Ledge answering: the handshake succeeded, and nothing was signed in.
        #expect((response as? HTTPURLResponse)?.statusCode == 401)
    }
}

import Foundation
import Hummingbird
import LedgeProto
import LedgeCore
@testable import LedgeServer

func makeTempDir(_ tag: String = "lg") throws -> URL {
    let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    let dir = base.appendingPathComponent("\(tag)-\(UInt32.random(in: 0...0xFFFFFF))", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func makeTestPaths() throws -> Paths {
    let home = try makeTempDir()
    return Paths(appSupport: home, dotLedge: home.appendingPathComponent("dot"))
}

struct Note: Codable, Sendable, Equatable { var text: String }

/// Policy double with overridable behaviour. Default: allow everything as loopback, redact nothing.
struct FakePolicy: AuthPolicy {
    var authorizeFn: @Sendable (RequestInfo) -> AuthDecision = { _ in .allow(.loopback) }
    var filterFn: @Sendable (String, AnySliceEnvelope, Principal) -> AnySliceEnvelope = { _, env, _ in env }
    var allowsFn: @Sendable (String, Principal) -> Bool = { _, _ in true }
    func authorize(_ req: RequestInfo) -> AuthDecision { authorizeFn(req) }
    func filter(sliceName: String, _ env: AnySliceEnvelope, principal: Principal) -> AnySliceEnvelope { filterFn(sliceName, env, principal) }
    func allows(action: String, principal: Principal) -> Bool { allowsFn(action, principal) }
}

/// Counts calls to the actions it claims.
final class CountingService: LedgeService, @unchecked Sendable {
    let name = "counting"
    private let lock = NSLock()
    private var _count = 0
    var count: Int { lock.withLock { _count } }
    func start(hub: Hub) async {}
    func stop() async {}
    func handle(action: String, params: Data) async throws -> Data? {
        guard action == "count.me" else { return nil }
        lock.withLock { _count += 1 }
        return Data("{}".utf8)
    }
}

/// A loopback UI listener on an ephemeral port with the real `LoopbackAuth`, a temp UI dir and a temp Ledge home.
struct ServerHarness {
    let hub: Hub
    let registry: ListenerRegistry
    let port: Int
    let token = "test-token-0123456789abcdef"
    let uiDir: URL
    let parentDir: URL

    static func start(
        policy: AuthPolicy? = nil, clock: LedgeClock = SystemClock(), services: [LedgeService] = [],
        extraRoutes: @escaping @Sendable (Router<LedgeRequestContext>) -> Void = { _ in }
    ) async throws -> ServerHarness {
        let parent = try makeTempDir()
        let ui = parent.appendingPathComponent("ui")
        try FileManager.default.createDirectory(at: ui, withIntermediateDirectories: true)
        try Data("<html>ledge-index</html>".utf8).write(to: ui.appendingPathComponent("index.html"))
        try Data("top-secret".utf8).write(to: parent.appendingPathComponent("secret.txt"))
        let hub = Hub(paths: try makeTestPaths(), clock: clock)
        await hub.setServices(services)
        let token = "test-token-0123456789abcdef"
        let registry = ListenerRegistry(hub: hub, token: token, uiDir: ui, clock: clock, logger: NullLogger())
        let port = try await registry.add(ListenerSpec(
            id: "loopback", bind: .hostname("127.0.0.1", port: 0), auth: policy ?? LoopbackAuth(token: token), extraRoutes: extraRoutes
        ))
        return ServerHarness(hub: hub, registry: registry, port: port, uiDir: ui, parentDir: parent)
    }

    var authHeaders: [String: String] { ["Cookie": "ledge_token=\(token)", "X-Ledge": "1"] }

    func get(_ path: String, headers: [String: String]? = nil) async throws -> HTTPReply {
        try await httpRequest(port: port, path: path, headers: headers ?? authHeaders)
    }
    func post(_ path: String, body: Data = Data("{}".utf8), headers: [String: String]? = nil) async throws -> HTTPReply {
        try await httpRequest(port: port, method: "POST", path: path, headers: headers ?? authHeaders, body: body)
    }
}

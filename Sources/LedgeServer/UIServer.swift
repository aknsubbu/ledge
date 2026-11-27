import Foundation
import LedgeCore

public struct ServerConfig: Sendable {
    public static let defaultPort = 47821
    public var port: Int
    public var uiDir: URL?

    public init(port: Int = ServerConfig.defaultPort, uiDir: URL? = nil) {
        self.port = port
        self.uiDir = uiDir
    }

    /// `LEDGE_PORT` and `LEDGE_UI_DIR` override the defaults (tests and dev runs).
    public static func fromEnvironment(_ env: [String: String] = ProcessInfo.processInfo.environment, bundledUI: URL? = nil) -> ServerConfig {
        let port = env["LEDGE_PORT"].flatMap { Int($0) } ?? defaultPort
        let ui = env["LEDGE_UI_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) } ?? bundledUI
        return ServerConfig(port: port, uiDir: ui)
    }
}

/// Owns both sides of the server: the `127.0.0.1` UI listener (through `ListenerRegistry`, so LAN listeners can be
/// added later) and the Unix-socket ingest server. Each runs in its own `ServiceGroup`.
public final class LedgeServer: @unchecked Sendable {
    public let hub: Hub
    public let token: String
    public let registry: ListenerRegistry
    public let ingest: IngestServer
    private let config: ServerConfig
    private let logger: LedgeLogging
    private var ingestTask: Task<Void, Error>?
    public private(set) var port: Int = 0

    public init(hub: Hub, config: ServerConfig, ingestHandler: IngestHandling = NullIngestHandler(),
                clock: LedgeClock = SystemClock(), logger: LedgeLogging = NullLogger()) throws {
        self.hub = hub
        self.config = config
        self.logger = logger
        self.token = try TokenStore.loadOrCreate(at: hub.paths.tokenFile)
        self.registry = ListenerRegistry(hub: hub, token: token, uiDir: config.uiDir, clock: clock, logger: logger)
        self.ingest = IngestServer(paths: hub.paths, handler: ingestHandler, logger: logger)
    }

    /// Fail fast (before any window opens) when the socket path is too long or another instance runs.
    public func acquire() throws { try ingest.acquire() }

    public func start() async throws {
        try acquire()
        let ingest = ingest
        ingestTask = Task { try await ingest.run() }
        try await ingest.waitUntilListening()
        port = try await registry.add(ListenerSpec(
            id: "loopback", bind: .hostname("127.0.0.1", port: config.port), auth: LoopbackAuth(token: token)
        ))
        logger.log(.info, "ledge listening on 127.0.0.1:\(port)")
    }

    public func stop() async {
        await registry.removeAll()
        ingest.shutdown()
        _ = try? await ingestTask?.value
        ingest.releaseLock()
    }
}

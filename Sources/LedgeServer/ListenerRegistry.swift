import Foundation
import Hummingbird
import HummingbirdTLS
import Logging
import NIOCore
import ServiceLifecycle
import LedgeProto
import LedgeCore

// FROZEN after T0.3 (index 2.2). L1's `LANService` adds and removes listeners through this API.

public struct TLSConfig: Sendable, Equatable {
    public var certPath: String
    public var keyPath: String
    public init(certPath: String, keyPath: String) { self.certPath = certPath; self.keyPath = keyPath }
}

public struct ListenerSpec: Sendable {
    public var id: String
    public var bind: BindAddress
    public var auth: any AuthPolicy
    /// Routes added next to the shared route table (e.g. the LAN pairing page). They run behind `auth` too.
    public var extraRoutes: @Sendable (Router<LedgeRequestContext>) -> Void
    /// Not implemented in T0.3: a non-nil value makes `add` throw `unsupported` (L1 owns TLS).
    public var tls: TLSConfig?

    public init(
        id: String, bind: BindAddress, auth: any AuthPolicy,
        extraRoutes: @escaping @Sendable (Router<LedgeRequestContext>) -> Void = { _ in }, tls: TLSConfig? = nil
    ) {
        self.id = id
        self.bind = bind
        self.auth = auth
        self.extraRoutes = extraRoutes
        self.tls = tls
    }
}

/// One-shot result that many tasks can await (the bound port of a listener).
private final class ReadyLatch: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Int, Error>?
    private var waiters: [CheckedContinuation<Int, Error>] = []

    func complete(_ r: Result<Int, Error>) {
        let pending: [CheckedContinuation<Int, Error>] = lock.withLock {
            guard result == nil else { return [] }
            result = r
            defer { waiters = [] }
            return waiters
        }
        for w in pending { w.resume(with: r) }
    }
    func wait() async throws -> Int {
        try await withCheckedThrowingContinuation { cont in
            lock.lock()
            if let result { lock.unlock(); cont.resume(with: result) } else { waiters.append(cont); lock.unlock() }
        }
    }
}

public actor ListenerRegistry {
    private struct Entry { let group: ServiceGroup; let task: Task<Void, Never> }

    private let hub: Hub
    private let token: String?
    private let uiDir: URL?
    private let clock: LedgeClock
    private let logger: LedgeLogging
    private let streams = StreamRegistry()
    private var entries: [String: Entry] = [:]

    public init(hub: Hub, token: String?, uiDir: URL?, clock: LedgeClock = SystemClock(), logger: LedgeLogging = NullLogger()) {
        self.hub = hub
        self.token = token
        self.uiDir = uiDir
        self.clock = clock
        self.logger = logger
    }

    /// Starts a listener and returns the port it is bound to (useful with port 0).
    @discardableResult
    public func add(_ spec: ListenerSpec) async throws -> Int {
        guard entries[spec.id] == nil else { throw LedgeError(code: .invalidState, message: "listener \(spec.id) already exists") }

        let tlsConfig: TLSConfiguration?
        if let tls = spec.tls {
            do {
                let certs = try NIOSSLCertificate.fromPEMFile(tls.certPath)
                let key = try NIOSSLPrivateKey(file: tls.keyPath, format: .pem)
                tlsConfig = TLSConfiguration.makeServerConfiguration(
                    certificateChain: certs.map { .certificate($0) },
                    privateKey: .privateKey(key)
                )
            } catch {
                throw LedgeError(code: .unavailable, message: "TLS certificate unreadable")
            }
        } else {
            tlsConfig = nil
        }

        let router = Router(context: LedgeRequestContext.self)
        let env = RouteEnvironment(hub: hub, policy: spec.auth, token: token, uiDir: uiDir, clock: clock, listenerId: spec.id, streams: streams, logger: logger)
        mountRoutes(on: router, env: env)
        spec.extraRoutes(router)

        var hbLogger = Logger(label: "ledge.ui.\(spec.id)")
        hbLogger.logLevel = .warning
        let ready = ReadyLatch()
        let app: Application<RouterResponder<LedgeRequestContext>>
        if let tlsConfig {
            app = try Application(
                router: router,
                server: .tls(.http1(), tlsConfiguration: tlsConfig),
                configuration: .init(address: spec.bind, serverName: "ledge-\(spec.id)"),
                onServerRunning: { channel in ready.complete(.success(channel.localAddress?.port ?? 0)) },
                logger: hbLogger
            )
        } else {
            app = Application(
                router: router,
                configuration: .init(address: spec.bind, serverName: "ledge-\(spec.id)"),
                onServerRunning: { channel in ready.complete(.success(channel.localAddress?.port ?? 0)) },
                logger: hbLogger
            )
        }
        var groupConfig = ServiceGroupConfiguration(services: [app], logger: hbLogger)
        groupConfig.maximumGracefulShutdownDuration = Duration.seconds(2)
        let group = ServiceGroup(configuration: groupConfig)
        let log = logger
        let id = spec.id
        let task = Task {
            do { try await group.run() } catch { log.log(.error, "listener \(id) stopped: \(error)") }
            ready.complete(.failure(LedgeError(code: .unavailable, message: "listener \(id) failed to start")))
        }
        entries[spec.id] = Entry(group: group, task: task)
        do {
            return try await ready.wait()
        } catch {
            entries[spec.id] = nil
            throw error
        }
    }

    /// Ends the listener's open streams, stops accepting, and returns once it is down (bounded by 2 s plus handler wind-down).
    public func remove(_ id: String) async {
        guard let entry = entries.removeValue(forKey: id) else { return }
        streams.close { listener, _ in listener == id }
        await entry.group.triggerGracefulShutdown()
        await entry.task.value
    }

    public func removeAll() async {
        for id in Array(entries.keys) { await remove(id) }
    }

    /// Ends the device's streams and refuses any it registers later.
    public func revokeStreams(deviceId: String) {
        streams.revoke(deviceId: deviceId)
    }

    /// Ends open SSE streams of every listener whose principal matches (e.g. a revoked device).
    public func closeStreams(where match: @Sendable (Principal) -> Bool) {
        streams.close { _, principal in match(principal) }
    }
}

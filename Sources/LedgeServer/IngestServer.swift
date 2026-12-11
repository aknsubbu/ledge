import Foundation
import Hummingbird
import Logging
import NIOCore
import ServiceLifecycle
import LedgeProto
import LedgeCore

public enum IngestError: Error, Equatable, CustomStringConvertible {
    /// `sockaddr_un.sun_path` holds 103 bytes plus NUL; Hummingbird would otherwise exit 0 with a misleading log (S5).
    case socketPathTooLong(Int)
    /// Another Ledge instance holds `run/ledge.lock`.
    case alreadyRunning
    case io(String)

    public var description: String {
        switch self {
        case .socketPathTooLong(let n): return "ingest socket path is \(n) bytes; the limit is 104 (shorten LEDGE_HOME)"
        case .alreadyRunning: return "another Ledge instance is already running"
        case .io(let m): return m
        }
    }
    /// Process exit code `main.swift` uses for this failure.
    public var exitCode: Int32 { 1 }
}

/// Result slot for "the socket is bound and chmod-ed" that can be awaited by many tasks.
private final class ListeningLatch: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Void, Error>?
    private var waiters: [CheckedContinuation<Void, Error>] = []
    func complete(_ r: Result<Void, Error>) {
        let pending: [CheckedContinuation<Void, Error>] = lock.withLock {
            guard result == nil else { return [] }
            result = r
            defer { waiters = [] }
            return waiters
        }
        for w in pending { w.resume(with: r) }
    }
    func wait() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            lock.lock()
            if let result { lock.unlock(); cont.resume(with: result) } else { waiters.append(cont); lock.unlock() }
        }
    }
}

/// Rejects connections whose peer uid is not ours. Runs on `channelActive`, before any byte is read.
private final class PeerCredentialHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = NIOAny
    private let getUID: @Sendable (any Channel) -> uid_t?
    private var accepted = false

    init(getUID: @escaping @Sendable (any Channel) -> uid_t?) { self.getUID = getUID }

    func channelActive(context: ChannelHandlerContext) {
        if getUID(context.channel) == geteuid() {
            accepted = true
            context.fireChannelActive()
        } else {
            context.close(promise: nil)
        }
    }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        if accepted { context.fireChannelRead(data) }   // else: dropped, the channel is closing
    }
}

/// The Unix-socket ingest side (index 3.5). Start order matters: validate the path, take the single-instance
/// lock, then bind. The lock comes first because Hummingbird deletes an existing socket file before binding,
/// so a second instance would silently steal the path (S5).
public final class IngestServer: Service, @unchecked Sendable {
    private let paths: Paths
    private let handler: IngestHandling
    private let logger: LedgeLogging
    private let latch = ListeningLatch()
    private let lock = NSLock()
    private var lockFD: Int32 = -1
    private let group: ServiceGroup

    public init(
        paths: Paths, handler: IngestHandling,
        peerUID: @escaping @Sendable (any Channel) -> uid_t? = IngestServer.defaultPeerUID,
        logger: LedgeLogging = NullLogger()
    ) {
        self.paths = paths
        self.handler = handler
        self.logger = logger

        let router = Router<BasicRequestContext>()
        let handler = handler
        router.post("ingest/hook") { request, _ -> Response in
            // The whole wait runs inside the inbound-close wrapper: if the shim dies, the task is cancelled (S5).
            try await request.body.consumeWithCancellationOnInboundClose { body in
                let buffer = try await body.collect(upTo: 4 * 1024 * 1024 + 64 * 1024)
                guard let ingest = try? JSONDecoder().decode(HookIngest.self, from: Data(buffer: buffer)) else {
                    throw HTTPError(.badRequest, message: "invalid hook body")
                }
                let reply = await handler.hook(ingest)
                guard ingest.event == "PermissionRequest" || (ingest.agent ?? .claude) != .claude else {
                    return Response(status: .noContent)
                }
                let json = try JSONEncoder().encode(reply)
                return Response(status: .ok, headers: [.contentType: "application/json"], body: .init(byteBuffer: ByteBuffer(data: json)))
            }
        }
        router.post("ingest/statusline") { request, _ -> Response in
            let buffer = try await request.body.collect(upTo: 4 * 1024 * 1024)
            guard let ingest = try? JSONDecoder().decode(StatuslineIngest.self, from: Data(buffer: buffer)) else {
                throw HTTPError(.badRequest, message: "invalid statusline body")
            }
            await handler.statusline(ingest)
            return Response(status: .noContent)
        }

        var hbLogger = Logger(label: "ledge.ingest")
        hbLogger.logLevel = .warning
        let socketPath = paths.ingestSocket.path
        let latch = latch
        let app = Application(
            router: router,
            server: .http1(additionalChannelHandlers: [PeerCredentialHandler(getUID: peerUID)]),
            configuration: .init(address: .unixDomainSocket(path: socketPath), serverName: "ledge-ingest"),
            onServerRunning: { _ in
                // Created 0755 by the bind; the 0700 parent directory covers the gap until this chmod.
                chmod(socketPath, 0o600)
                latch.complete(.success(()))
            },
            logger: hbLogger
        )
        var config = ServiceGroupConfiguration(services: [app], logger: hbLogger)
        config.maximumGracefulShutdownDuration = Duration.seconds(2)   // backstop against held handlers (S5)
        self.group = ServiceGroup(configuration: config)
    }

    /// Validates the socket path, creates `run/` (0700) and takes the single-instance lock. Idempotent.
    public func acquire() throws {
        lock.lock(); defer { lock.unlock() }
        guard lockFD < 0 else { return }
        let length = paths.ingestSocket.path.utf8.count
        guard length < 104 else { throw IngestError.socketPathTooLong(length) }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: paths.run, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: paths.run.path)
        } catch { throw IngestError.io("cannot create run directory") }
        let fd = open(paths.lockFile.path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { throw IngestError.io("cannot open lock file") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw IngestError.alreadyRunning
        }
        lockFD = fd
    }

    public func releaseLock() {
        lock.lock(); defer { lock.unlock() }
        if lockFD >= 0 { close(lockFD); lockFD = -1 }
    }

    /// Runs until `shutdown()` or cancellation; releases the lock when the server is down.
    public func run() async throws {
        try acquire()
        defer { releaseLock() }
        do {
            try await group.run()
        } catch {
            latch.complete(.failure(error))
            throw error
        }
        latch.complete(.failure(IngestError.io("ingest server stopped before it started listening")))
    }

    /// Graceful stop; held `PermissionRequest` handlers are cut off after 2 s.
    public func shutdown() {
        let group = group
        Task { await group.triggerGracefulShutdown() }
    }

    /// Returns once the socket is bound and mode 0600; throws if the server failed to start.
    public func waitUntilListening() async throws { try await latch.wait() }

    /// `LOCAL_PEERCRED` of the accepted Unix socket. Must run on the channel's event loop (the option future is
    /// already complete there), which is where `PeerCredentialHandler` calls it.
    public static let defaultPeerUID: @Sendable (any Channel) -> uid_t? = { channel in
        guard let provider = channel as? any SocketOptionProvider else { return nil }
        let uid = LockedBox<uid_t?>(nil)
        let future: EventLoopFuture<xucred> = provider.unsafeGetSocketOption(
            level: NIOBSDSocket.OptionLevel(rawValue: 0),    // SOL_LOCAL
            name: NIOBSDSocket.Option(rawValue: 1)           // LOCAL_PEERCRED
        )
        future.whenSuccess { uid.value = $0.cr_uid }
        return uid.value
    }
}

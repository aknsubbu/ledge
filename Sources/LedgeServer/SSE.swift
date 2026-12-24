import Foundation
import Hummingbird
import NIOCore
import LedgeProto
import LedgeCore

/// Open SSE streams, so a listener removal or a device revoke can end them.
final class StreamRegistry: @unchecked Sendable {
    private struct Entry { let listenerId: String; let principal: Principal; let close: @Sendable () -> Void }
    private let lock = NSLock()
    private var entries: [UUID: Entry] = [:]
    /// Device ids are never reused, so a revoked one stays refused for the life of the registry.
    private var revoked: Set<String> = []

    func register(id: UUID, listenerId: String, principal: Principal, close: @escaping @Sendable () -> Void) {
        // A request authenticated just before a revocation can register just after it.
        let refused = lock.withLock { () -> Bool in
            if case .device(let device, _) = principal, revoked.contains(device) { return true }
            entries[id] = Entry(listenerId: listenerId, principal: principal, close: close)
            return false
        }
        if refused { close() }
    }
    func revoke(deviceId: String) {
        lock.withLock { _ = revoked.insert(deviceId) }
        self.close { _, principal in
            if case .device(let device, _) = principal { return device == deviceId }
            return false
        }
    }
    func unregister(_ id: UUID) { lock.withLock { entries[id] = nil } }

    func close(where match: (String, Principal) -> Bool) {
        let hit = lock.withLock { entries.values.filter { match($0.listenerId, $0.principal) } }
        for e in hit { e.close() }
    }
}

/// One SSE connection. `close()` is idempotent and can be called from any trigger: the client leaving
/// (inbound close or failed write), `StreamRegistry`, or the registry shutting the listener down.
private final class SSEConnection: @unchecked Sendable {
    private let channel: any Channel
    private let lock = NSLock()
    private var closed = false
    private var producer: Task<Void, Never>?
    private let cont: AsyncStream<ByteBuffer>.Continuation
    private let cleanup: @Sendable () -> Void

    init(channel: any Channel, cont: AsyncStream<ByteBuffer>.Continuation, cleanup: @escaping @Sendable () -> Void) {
        self.channel = channel
        self.cont = cont
        self.cleanup = cleanup
    }
    func setProducer(_ t: Task<Void, Never>) {
        lock.lock()
        if closed { lock.unlock(); t.cancel() } else { producer = t; lock.unlock() }
    }
    func send(_ frame: ByteBuffer) -> Bool {
        switch cont.yield(frame) {
        case .enqueued: return true
        case .dropped:
            close(abortTransport: true)
            return false
        case .terminated: return false
        @unknown default: return false
        }
    }

    func close(abortTransport: Bool = false) {
        lock.lock()
        let already = closed
        closed = true
        let task = producer
        lock.unlock()
        if already { return }
        // Finishing the stream alone cannot interrupt a writer suspended on socket backpressure.
        if abortTransport { channel.close(promise: nil) }
        task?.cancel()
        cont.finish()
        cleanup()
    }
}

private func sseFrame(_ name: String, _ env: AnySliceEnvelope) -> ByteBuffer? {
    let event = JSONValue.object(["name": .string(name), "slice": (try? JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(env))) ?? .null])
    guard let data = try? JSONEncoder().encode(event) else { return nil }
    var buf = ByteBuffer()
    buf.writeString("event: slice\ndata: ")
    buf.writeData(data)
    buf.writeString("\n\n")
    return buf
}

/// `GET /api/events`: `event: slice` frames (filtered per principal) and a `: ping` comment every 15 s on the
/// injected clock. Clients fetch `/api/snapshot` themselves after (re)connecting.
func sseResponse(request: Request, context: LedgeRequestContext, env: RouteEnvironment) async -> Response {
    // A missed update requires a fresh snapshot. Close on overflow rather than silently dropping it.
    let (stream, cont) = AsyncStream<ByteBuffer>.makeStream(bufferingPolicy: .bufferingOldest(32))
    let principal = context.principal
    let hooks = context.streamHooks
    let hub = env.hub, policy = env.policy, clock = env.clock
    let updates = await hub.subscribe()
    let remote: Bool = if case .device(_, .control) = principal { true } else { false }
    let device: String? = if case .device(let id, _) = principal { id } else { nil }
    await hub.clientConnected(remote: remote, device: device)

    let registryId = UUID()
    let streams = env.streams
    let conn = SSEConnection(channel: context.channel, cont: cont) {
        streams.unregister(registryId)
        hooks.fire()
        Task { await hub.clientDisconnected(remote: remote, device: device) }
    }
    cont.onTermination = { _ in conn.close() }
    streams.register(id: registryId, listenerId: env.listenerId, principal: principal) { conn.close(abortTransport: true) }

    conn.setProducer(Task {
        var hello = ByteBuffer(); hello.writeString(": connected\n\n")
        guard conn.send(hello) else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await update in updates {
                    let filtered = policy.filter(sliceName: update.name, update.envelope, principal: principal)
                    if let frame = sseFrame(update.name, filtered), !conn.send(frame) { return }
                }
            }
            group.addTask {
                while !Task.isCancelled {
                    do { try await clock.sleep(for: .seconds(15)) } catch { return }
                    var ping = ByteBuffer(); ping.writeString(": ping\n\n")
                    guard conn.send(ping) else { return }
                }
            }
            await group.waitForAll()
        }
    })

    var headers = HTTPFields()
    headers[.contentType] = "text/event-stream"
    headers[.cacheControl] = "no-cache"
    let body = ResponseBody { writer in
        defer { conn.close() }
        // Inbound close (client gone) ends the stream even while no event is being written.
        try await request.body.withInboundCloseHandler({
            for await frame in stream {
                let deadline = Task {
                    do {
                        try await clock.sleep(for: .seconds(30))
                        try Task.checkCancellation()
                    } catch { return }
                    conn.close(abortTransport: true)
                }
                defer { deadline.cancel() }
                try await writer.write(frame)
            }
        }, onInboundClosed: { conn.close() })
        try await writer.finish(nil)
    }
    return Response(status: .ok, headers: headers, body: body)
}

final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ v: T) { _value = v }
    var value: T {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}

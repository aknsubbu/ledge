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

    func register(listenerId: String, principal: Principal, close: @escaping @Sendable () -> Void) -> UUID {
        let id = UUID()
        lock.withLock { entries[id] = Entry(listenerId: listenerId, principal: principal, close: close) }
        return id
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
    private let lock = NSLock()
    private var closed = false
    private var producer: Task<Void, Never>?
    private let cont: AsyncStream<ByteBuffer>.Continuation
    private let cleanup: @Sendable () -> Void

    init(cont: AsyncStream<ByteBuffer>.Continuation, cleanup: @escaping @Sendable () -> Void) {
        self.cont = cont
        self.cleanup = cleanup
    }
    func setProducer(_ t: Task<Void, Never>) {
        lock.lock()
        if closed { lock.unlock(); t.cancel() } else { producer = t; lock.unlock() }
    }
    func close() {
        lock.lock()
        let already = closed
        closed = true
        let task = producer
        lock.unlock()
        if already { return }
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
    let (stream, cont) = AsyncStream<ByteBuffer>.makeStream(bufferingPolicy: .unbounded)
    let principal = context.principal
    let hooks = context.streamHooks
    let hub = env.hub, policy = env.policy, clock = env.clock
    let updates = await hub.subscribe()
    await hub.clientConnected()

    let registryId = LockedBox<UUID?>(nil)
    let streams = env.streams
    let conn = SSEConnection(cont: cont) {
        if let id = registryId.value { streams.unregister(id) }
        hooks.fire()
        Task { await hub.clientDisconnected() }
    }
    registryId.value = streams.register(listenerId: env.listenerId, principal: principal) { conn.close() }
    cont.onTermination = { _ in conn.close() }

    conn.setProducer(Task {
        var hello = ByteBuffer(); hello.writeString(": connected\n\n")
        cont.yield(hello)
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await update in updates {
                    let filtered = policy.filter(sliceName: update.name, update.envelope, principal: principal)
                    if let frame = sseFrame(update.name, filtered) { cont.yield(frame) }
                }
            }
            group.addTask {
                while !Task.isCancelled {
                    do { try await clock.sleep(for: .seconds(15)) } catch { return }
                    var ping = ByteBuffer(); ping.writeString(": ping\n\n")
                    cont.yield(ping)
                }
            }
            await group.waitForAll()
        }
    })

    var headers = HTTPFields()
    headers[.contentType] = "text/event-stream"
    headers[.cacheControl] = "no-cache"
    let body = ResponseBody { writer in
        // Inbound close (client gone) ends the stream even while no event is being written.
        try await request.body.withInboundCloseHandler({
            try await writer.write(stream)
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

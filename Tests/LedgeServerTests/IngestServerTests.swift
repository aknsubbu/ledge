import Foundation
import Testing
import LedgeProto
import LedgeCore
import NIOCore
@testable import LedgeServer

/// Handler double. `PermissionRequest` is held until `release(_:)` or until its task is cancelled.
final class RecordingHandler: IngestHandling, @unchecked Sendable {
    private let lock = NSLock()
    private var _hooks: [HookIngest] = []
    private var _statuslines: [StatuslineIngest] = []
    private var _cancelled = false
    private var _holding = 0
    private let release = AsyncStream<HookReply>.makeStream()

    var hooks: [HookIngest] { lock.withLock { _hooks } }
    var statuslines: [StatuslineIngest] { lock.withLock { _statuslines } }
    var sawCancellation: Bool { lock.withLock { _cancelled } }
    var holding: Int { lock.withLock { _holding } }
    func release(_ reply: HookReply) { release.continuation.yield(reply) }

    func hook(_ ingest: HookIngest) async -> HookReply {
        lock.withLock { _hooks.append(ingest) }
        guard ingest.event == "PermissionRequest" else { return HookReply(decision: .none) }
        lock.withLock { _holding += 1 }
        defer { lock.withLock { _holding -= 1 } }
        for await reply in release.stream { return reply }
        // The stream ends early only when this task is cancelled.
        lock.withLock { _cancelled = Task.isCancelled }
        return HookReply(decision: .none)
    }
    func statusline(_ ingest: StatuslineIngest) async { lock.withLock { _statuslines.append(ingest) } }
}

struct IngestHarness {
    let server: IngestServer
    let paths: Paths
    let task: Task<Void, Error>
    var socket: String { paths.ingestSocket.path }

    static func start(handler: IngestHandling, peerUID: (@Sendable (any Channel) -> uid_t?)? = nil, paths: Paths? = nil) async throws -> IngestHarness {
        let paths = try paths ?? makeTestPaths()
        let server = IngestServer(paths: paths, handler: handler, peerUID: peerUID ?? IngestServer.defaultPeerUID, logger: NullLogger())
        try server.acquire()
        let task = Task { try await server.run() }
        try await server.waitUntilListening()
        return IngestHarness(server: server, paths: paths, task: task)
    }

    func post(_ path: String, body: Data) async throws -> HTTPReply {
        let conn = try RawConnection.unix(path: socket)
        return try await exchange(conn, method: "POST", path: path, host: "ledge", headers: ["Content-Type": "application/json"], body: body, timeout: 5)
    }
}

enum Fixture {
    static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("contracts/fixtures")
    }()
    static func hook(_ name: String) throws -> Data { try Data(contentsOf: root.appendingPathComponent("hooks/\(name).json")) }
    static func statusline(_ name: String) throws -> Data {
        // statusline fixtures are raw stdin; wrap them as the shim would.
        let raw = try Data(contentsOf: root.appendingPathComponent("statusline/\(name).json"))
        let payload = try JSONDecoder().decode(JSONValue.self, from: raw)
        return try JSONEncoder().encode(StatuslineIngest(payload: payload, ts: 1))
    }
}

@Suite struct IngestServerTests {
    @Test func taggedAgentEventsReturnDecisionBodies() async throws {
        struct DenyingHandler: IngestHandling {
            func hook(_ ingest: HookIngest) async -> HookReply { HookReply(decision: .deny, message: "owner denied") }
            func statusline(_ ingest: StatuslineIngest) async {}
        }
        let h = try await IngestHarness.start(handler: DenyingHandler())
        defer { h.server.shutdown() }
        let cases: [(String, AgentKind?, Int)] = [
            ("PreToolUse", .grok, 200), ("permissionRequest", .copilot, 200),
            ("PreToolUse", .codex, 204), ("Stop", .codex, 204), ("PermissionRequest", .codex, 200),
            ("PreToolUse", nil, 204), ("PreToolUse", .claude, 204),
        ]
        for (event, agent, status) in cases {
            let ingest = HookIngest(event: event, payload: .object([:]), ts: 1, agent: agent)
            let reply = try await h.post("/ingest/hook", body: JSONEncoder().encode(ingest))
            #expect(reply.status == status)
            if status == 200 {
                #expect((try? JSONDecoder().decode(HookReply.self, from: reply.body)) == HookReply(decision: .deny, message: "owner denied"))
            } else {
                #expect(reply.body.isEmpty)
            }
        }
    }

    @Test func acceptsFourMiBPayloadPlusEnvelope() async throws {
        let h = try await IngestHarness.start(handler: RecordingHandler())
        defer { h.server.shutdown() }
        // Craft a HookIngest whose raw `payload` field alone is exactly 4 MiB.
        let prefix = #"{"k":""#
        let suffix = #""}"#
        let valueLen = 4 * 1024 * 1024 - prefix.utf8.count - suffix.utf8.count
        let payload = prefix + String(repeating: "a", count: valueLen) + suffix
        #expect(payload.utf8.count == 4 * 1024 * 1024)
        let body = Data(#"{"v":1,"event":"PreToolUse","agent":"grok","payload":\#(payload),"claudePid":null,"tty":null,"termProgram":null,"tmux":false,"ts":1}"#.utf8)
        let reply = try await h.post("/ingest/hook", body: body)
        #expect(reply.status == 200)
    }

    @Test func testSocketIs0600AndRunDirIs0700() async throws {
        let h = try await IngestHarness.start(handler: RecordingHandler())
        let sockMode = try FileManager.default.attributesOfItem(atPath: h.socket)[.posixPermissions] as? Int
        let dirMode = try FileManager.default.attributesOfItem(atPath: h.paths.run.path)[.posixPermissions] as? Int
        #expect(sockMode == 0o600)
        #expect(dirMode == 0o700)
        h.server.shutdown(); _ = try? await h.task.value
    }

    @Test func testSocketIs0600AfterBind() async throws {
        // Hummingbird creates the socket 0755; the chmod must have happened by the time the server reports ready.
        let h = try await IngestHarness.start(handler: RecordingHandler())
        var st = stat()
        #expect(stat(h.socket, &st) == 0)
        #expect(st.st_mode & 0o777 == 0o600)
        h.server.shutdown(); _ = try? await h.task.value
    }

    @Test func testNonDecisionEventReturns204AndHandlerCalledOnce() async throws {
        let handler = RecordingHandler()
        let h = try await IngestHarness.start(handler: handler)
        let r = try await h.post("/ingest/hook", body: try Fixture.hook("PreToolUse"))
        #expect(r.status == 204)
        #expect(handler.hooks.count == 1)
        #expect(handler.hooks.first?.event == "PreToolUse")
        h.server.shutdown(); _ = try? await h.task.value
    }

    @Test func testStatuslineReturns204() async throws {
        let handler = RecordingHandler()
        let h = try await IngestHarness.start(handler: handler)
        let r = try await h.post("/ingest/statusline", body: try Fixture.statusline("full"))
        #expect(r.status == 204)
        #expect(handler.statuslines.count == 1)
        h.server.shutdown(); _ = try? await h.task.value
    }

    @Test func testBadBodyIs400AndUnknownPathIs404() async throws {
        let h = try await IngestHarness.start(handler: RecordingHandler())
        #expect(try await h.post("/ingest/hook", body: Data("{nope".utf8)).status == 400)
        #expect(try await h.post("/ingest/other", body: Data("{}".utf8)).status == 404)
        h.server.shutdown(); _ = try? await h.task.value
    }

    @Test func testPermissionRequestResponseIsHeldUntilHandlerReturns() async throws {
        let handler = RecordingHandler()
        let h = try await IngestHarness.start(handler: handler)
        let conn = try RawConnection.unix(path: h.socket)
        let body = try Fixture.hook("PermissionRequest")
        conn.send(buildRequest(method: "POST", path: "/ingest/hook", host: "ledge", headers: [:], bodyLength: body.count))
        conn.send(body)
        #expect(await eventually { handler.holding == 1 })
        // Nothing comes back while the handler is pending.
        #expect(await conn.read(until: "HTTP/1.1", timeout: 0.4) == nil)
        handler.release(HookReply(decision: .allow))
        let (raw, _) = await conn.readAll(timeout: 5)
        let reply = try #require(parseReply(raw))
        #expect(reply.status == 200)
        #expect(try JSONDecoder().decode(HookReply.self, from: reply.body) == HookReply(decision: .allow))
        h.server.shutdown(); _ = try? await h.task.value
    }

    @Test func testClosingConnectionMidHoldCancelsHandlerTask() async throws {
        let handler = RecordingHandler()
        let h = try await IngestHarness.start(handler: handler)
        let conn = try RawConnection.unix(path: h.socket)
        let body = try Fixture.hook("PermissionRequest")
        conn.send(buildRequest(method: "POST", path: "/ingest/hook", host: "ledge", headers: [:], bodyLength: body.count))
        conn.send(body)
        #expect(await eventually { handler.holding == 1 })
        conn.close()
        #expect(await eventually { handler.sawCancellation })
        #expect(await eventually { handler.holding == 0 })
        h.server.shutdown(); _ = try? await h.task.value
    }

    @Test func testPeerUidMismatchRefusesConnection() async throws {
        let handler = RecordingHandler()
        let h = try await IngestHarness.start(handler: handler, peerUID: { _ in geteuid() + 1 })
        let conn = try RawConnection.unix(path: h.socket)
        let body = try Fixture.hook("PreToolUse")
        conn.send(buildRequest(method: "POST", path: "/ingest/hook", host: "ledge", headers: [:], bodyLength: body.count))
        conn.send(body)
        let (raw, _) = await conn.readAll(timeout: 3)
        #expect(parseReply(raw) == nil)
        #expect(handler.hooks.isEmpty)
        h.server.shutdown(); _ = try? await h.task.value
    }

    @Test func testRealPeerUidCheckAcceptsSameUser() async throws {
        let handler = RecordingHandler()
        let h = try await IngestHarness.start(handler: handler)   // default getter reads LOCAL_PEERCRED
        #expect(try await h.post("/ingest/hook", body: try Fixture.hook("Stop")).status == 204)
        h.server.shutdown(); _ = try? await h.task.value
    }

    @Test func testRejectsOverlongSocketPath() throws {
        var dir = try makeTempDir()
        while dir.appendingPathComponent("run/ingest.sock").path.utf8.count < 110 {
            dir = dir.appendingPathComponent("long-segment-for-padding")
        }
        let paths = Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot"))
        let server = IngestServer(paths: paths, handler: RecordingHandler(), peerUID: IngestServer.defaultPeerUID, logger: NullLogger())
        do {
            try server.acquire()
            Issue.record("expected socketPathTooLong")
        } catch let e as IngestError {
            guard case .socketPathTooLong(let n) = e else { Issue.record("wrong error \(e)"); return }
            #expect(n >= 104)
            #expect(String(describing: e).contains("104"))
        }
    }

    @Test func testSecondInstanceExitsNonZero() async throws {
        let paths = try makeTestPaths()
        let first = try await IngestHarness.start(handler: RecordingHandler(), paths: paths)
        let second = IngestServer(paths: paths, handler: RecordingHandler(), peerUID: IngestServer.defaultPeerUID, logger: NullLogger())
        do {
            try second.acquire()
            Issue.record("second instance must not acquire the lock")
        } catch let e as IngestError {
            #expect(e == .alreadyRunning)
            #expect(e.exitCode != 0)
        }
        // The first instance still owns the path and keeps serving.
        let r = try await first.post("/ingest/hook", body: try Fixture.hook("Stop"))
        #expect(r.status == 204)
        first.server.shutdown(); _ = try? await first.task.value
        // After a clean shutdown the lock is free again.
        let third = IngestServer(paths: paths, handler: RecordingHandler(), peerUID: IngestServer.defaultPeerUID, logger: NullLogger())
        try third.acquire()
        third.releaseLock()
    }

    @Test func testShutdownBoundedWithHeldHandler() async throws {
        let handler = RecordingHandler()
        let h = try await IngestHarness.start(handler: handler)
        let conn = try RawConnection.unix(path: h.socket)
        let body = try Fixture.hook("PermissionRequest")
        conn.send(buildRequest(method: "POST", path: "/ingest/hook", host: "ledge", headers: [:], bodyLength: body.count))
        conn.send(body)
        #expect(await eventually { handler.holding == 1 })

        let began = Date()
        h.server.shutdown()
        _ = try? await h.task.value
        #expect(Date().timeIntervalSince(began) < 4)
        _ = conn
    }
}

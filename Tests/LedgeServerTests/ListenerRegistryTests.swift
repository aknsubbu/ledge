import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeServer

@Suite struct ListenerRegistryTests {
    @Test func testAddSecondListenerServesSameRoutes() async throws {
        let h = try await ServerHarness.start()
        await h.hub.publish("note", status: .ok, message: nil, data: Note(text: "shared"))
        let second = try await h.registry.add(ListenerSpec(
            id: "second", bind: .hostname("127.0.0.1", port: 0), auth: FakePolicy(),
            extraRoutes: { router in router.get("extra/ping") { _, _ in "pong" } }
        ))
        #expect(second != h.port)
        let r = try await httpRequest(port: second, path: "/api/snapshot")
        #expect(r.status == 200)
        #expect(r.text.contains("shared"))
        #expect(try await httpRequest(port: second, path: "/extra/ping").text == "pong")
        // The first listener has no extra route and still works.
        #expect(try await h.get("/extra/ping", headers: [:]).status == 404)
        #expect(try await h.get("/api/snapshot").status == 200)
    }

    @Test func testRemoveListenerRefusesNewConnectionsAndClosesSSE() async throws {
        let h = try await ServerHarness.start()
        let port = try await h.registry.add(ListenerSpec(id: "lan", bind: .hostname("127.0.0.1", port: 0), auth: FakePolicy()))
        let sse = try openRequest(port: port, path: "/api/events")
        #expect(await eventually { await h.hub.connectedClients == 1 })

        let began = Date()
        await h.registry.remove("lan")
        #expect(Date().timeIntervalSince(began) < 4)
        #expect(await sse.waitForClose(timeout: 3))
        #expect(await eventually { await h.hub.connectedClients == 0 })
        #expect(throws: POSIXError.self) { _ = try RawConnection.tcp(port: port) }
        // The other listener is unaffected.
        #expect(try await h.get("/api/snapshot").status == 200)
    }

    @Test func testAuthPolicyFilterAppliedToSnapshotAndSSE() async throws {
        var policy = FakePolicy()
        policy.filterFn = { name, env, _ in
            guard name == "note" else { return env }
            var out = env
            out.data = .object(["text": .string("REDACTED")])
            return out
        }
        let h = try await ServerHarness.start(policy: policy)
        await h.hub.publish("note", status: .ok, message: nil, data: Note(text: "secret"))

        let snap = try await httpRequest(port: h.port, path: "/api/snapshot")
        #expect(snap.text.contains("REDACTED"))
        #expect(!snap.text.contains("secret"))

        let conn = try openRequest(port: h.port, path: "/api/events")
        #expect(await eventually { await h.hub.connectedClients == 1 })
        await h.hub.publish("note", status: .ok, message: nil, data: Note(text: "secret2"))
        let text = try #require(await conn.read(until: "REDACTED", timeout: 5))
        #expect(!text.contains("secret2"))
    }

    @Test func testAuthPolicyAllowsDeniesActionBeforeRouting() async throws {
        var policy = FakePolicy()
        policy.allowsFn = { action, _ in action != "count.me" }
        let svc = CountingService()
        let h = try await ServerHarness.start(policy: policy, services: [svc])
        let r = try await httpRequest(port: h.port, method: "POST", path: "/api/actions/count.me", body: Data("{}".utf8))
        #expect(r.status == 403)
        #expect((r.json?["error"] as? [String: Any])?["code"] as? String == "denied")
        #expect(svc.count == 0)
    }

    @Test func testCloseStreamsWherePrincipalMatches() async throws {
        var policy = FakePolicy()
        policy.authorizeFn = { req in
            switch req.headers["x-test-device"] {
            case "d1": return .allow(.device(id: "d1", scope: .control))
            case "d2": return .allow(.device(id: "d2", scope: .view))
            default: return .allow(.loopback)
            }
        }
        let h = try await ServerHarness.start(policy: policy)
        let d1 = try openRequest(port: h.port, path: "/api/events", headers: ["X-Test-Device": "d1"])
        let d2 = try openRequest(port: h.port, path: "/api/events", headers: ["X-Test-Device": "d2"])
        #expect(await eventually { await h.hub.connectedClients == 2 })

        await h.registry.closeStreams { principal in
            if case .device(let id, _) = principal { return id == "d1" }
            return false
        }
        #expect(await d1.waitForClose(timeout: 3))
        #expect(await eventually { await h.hub.connectedClients == 1 })
        // d2 still receives events.
        await h.hub.publish("note", status: .ok, message: nil, data: Note(text: "still-here"))
        #expect(await d2.read(until: "still-here", timeout: 5) != nil)
    }

    @Test func testOnStreamCloseHookFiresWhenStreamEnds() async throws {
        final class Flag: @unchecked Sendable {
            let lock = NSLock(); var v = false
            func set() { lock.withLock { v = true } }
            var value: Bool { lock.withLock { v } }
        }
        let fired = Flag()
        var policy = FakePolicy()
        policy.authorizeFn = { req in
            req.onStreamClose { fired.set() }
            return .allow(.loopback)
        }
        let h = try await ServerHarness.start(policy: policy)
        let conn = try openRequest(port: h.port, path: "/api/events")
        #expect(await eventually { await h.hub.connectedClients == 1 })
        #expect(!fired.value)
        conn.close()
        #expect(await eventually { fired.value })
    }

    @Test func testDuplicateListenerIdIsRejected() async throws {
        let h = try await ServerHarness.start()
        await #expect(throws: LedgeError.self) {
            _ = try await h.registry.add(ListenerSpec(id: "loopback", bind: .hostname("127.0.0.1", port: 0), auth: FakePolicy()))
        }
    }
}

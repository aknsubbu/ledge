import Foundation
import Darwin
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeServer

@Suite struct UIServerTests {
    @Test func testSnapshotReturnsPublishedSlices() async throws {
        let h = try await ServerHarness.start()
        await h.hub.publish("note", status: .ok, message: nil, data: Note(text: "hello"))
        let r = try await h.get("/api/snapshot")
        #expect(r.status == 200)
        let slices = try #require(r.json?["slices"] as? [String: Any])
        let note = try #require(slices["note"] as? [String: Any])
        #expect(note["rev"] as? Int == 1)
        #expect((note["data"] as? [String: Any])?["text"] as? String == "hello")
    }

    @Test func testEventsEmitSliceEventAfterPublish() async throws {
        let h = try await ServerHarness.start()
        let conn = try openRequest(port: h.port, path: "/api/events", headers: h.authHeaders)
        #expect(await eventually { await h.hub.connectedClients == 1 })
        await h.hub.publish("note", status: .ok, message: nil, data: Note(text: "pushed"))
        let text = try #require(await conn.read(until: "\"pushed\"", timeout: 5))
        #expect(text.contains("text/event-stream"))
        #expect(text.contains("event: slice"))
        #expect(text.contains("\"name\":\"note\""))
    }

    @Test func testEventsEmitPingEvery15Seconds() async throws {
        let clock = ManualClock()
        let h = try await ServerHarness.start(clock: clock)
        let conn = try openRequest(port: h.port, path: "/api/events", headers: h.authHeaders)
        #expect(await eventually { clock.sleeperCount >= 1 })
        clock.advance(by: .seconds(15))
        #expect(await conn.read(until: ": ping", timeout: 5) != nil)
    }

    @Test func testRootServesIndexHtmlWithoutAuth() async throws {
        let h = try await ServerHarness.start()
        let r = try await h.get("/", headers: [:])
        #expect(r.status == 200)
        #expect(r.text == "<html>ledge-index</html>")
        #expect(r.headers["content-type"]?.hasPrefix("text/html") == true)
    }

    @Test func testPathTraversalIs404() async throws {
        let h = try await ServerHarness.start()
        for path in ["/..%2fsecret.txt", "/%2e%2e/secret.txt", "/../secret.txt", "/a%2f..%2f..%2fsecret.txt", "/%2e%2e%2fsecret.txt"] {
            // RequestGuard refuses the path (400) before it reaches routing; even with a valid cookie it never serves.
            let r = try await h.get(path)
            #expect(r.status == 400 || r.status == 404, "path \(path) gave \(r.status)")
            #expect(!r.text.contains("top-secret"))
            // Defence in depth: the file lookup itself also refuses it.
            #expect(StaticFiles(root: h.uiDir).resolve(path, under: h.uiDir) == nil, "resolve \(path)")
        }
        #expect(try await h.get("/missing.js").status == 404)
    }

    @Test func testUnknownActionReturnsNotFoundBody() async throws {
        let h = try await ServerHarness.start()
        let r = try await h.post("/api/actions/nope")
        #expect(r.json?["ok"] as? Bool == false)
        #expect((r.json?["error"] as? [String: Any])?["code"] as? String == "notFound")
    }

    @Test func testBodyLimit16MB() async throws {
        let h = try await ServerHarness.start()
        let ok = try await h.post("/api/actions/nope", body: Data(repeating: 0x20, count: 15 * 1024 * 1024) + Data("{}".utf8))
        #expect(ok.status == 200)
        let big = try await h.post("/api/actions/nope", body: Data(repeating: 0x20, count: 17 * 1024 * 1024))
        #expect(big.status == 413)
    }

    @Test func testActionRoutesToServiceAndReturnsOk() async throws {
        let svc = CountingService()
        let h = try await ServerHarness.start(services: [svc])
        let r = try await h.post("/api/actions/count.me")
        #expect(r.json?["ok"] as? Bool == true)
        #expect(svc.count == 1)
    }

    @Test func testAssetsUnknownKindIs404() async throws {
        let h = try await ServerHarness.start()
        #expect(try await h.get("/api/assets/nokind/x.png").status == 404)
    }

    @Test func testAssetIdWithSlashDotDotOrEncodedSlashIs404() async throws {
        let h = try await ServerHarness.start()
        await h.hub.registerAsset(kind: "capture") { _ in AssetData(bytes: Data("x".utf8), contentType: "image/png") }
        for id in ["..", ".", "a%2fb", "a%2Fb", "%2e%2e", "a%00b"] {
            let status = try await h.get("/api/assets/capture/\(id)").status
            #expect(status == 400 || status == 404, "id \(id) gave \(status)")
        }
        #expect(try await h.get("/api/assets/capture/a%20b").status == 404)
        #expect(try await h.get("/api/assets/capture/a/b").status == 404)
    }

    @Test func testAssetProviderBytesAndContentTypeReturned() async throws {
        let h = try await ServerHarness.start()
        await h.hub.registerAsset(kind: "artwork") { id in
            id == "rev-1.png" ? AssetData(bytes: Data([0x89, 0x50, 0x4e, 0x47]), contentType: "image/png") : nil
        }
        let r = try await h.get("/api/assets/artwork/rev-1.png")
        #expect(r.status == 200)
        #expect(r.headers["content-type"] == "image/png")
        #expect(r.body == Data([0x89, 0x50, 0x4e, 0x47]))
        #expect(try await h.get("/api/assets/artwork/other.png").status == 404)
    }

    @Test func testAssetsRequireAuth() async throws {
        let h = try await ServerHarness.start()
        await h.hub.registerAsset(kind: "artwork") { _ in AssetData(bytes: Data("x".utf8), contentType: "image/png") }
        #expect(try await h.get("/api/assets/artwork/a.png", headers: [:]).status == 401)
    }

    @Test func testUnknownApiPathIs404() async throws {
        let h = try await ServerHarness.start()
        #expect(try await h.get("/api/nothing").status == 404)
    }
}

@Suite struct SSETests {
    @Test(arguments: [false, true])
    func testStalledSSEClosesWithoutInterruptingActiveClient(useWriteDeadline: Bool) async throws {
        let clock = ManualClock()
        let h = try await ServerHarness.start(clock: clock)
        do {
            let port: Int
            let stalledHeaders: [String: String]
            let activeHeaders: [String: String]
            var loopback: RawConnection?
            if useWriteDeadline {
                port = h.port
                stalledHeaders = h.authHeaders
                activeHeaders = h.authHeaders
            } else {
                port = try reserveLoopbackPort()
                let store = DeviceStore(file: h.parentDir.appendingPathComponent("devices.json"), clock: clock) { _ in }
                let (_, stalledToken) = try store.add(name: "Stalled fixture", scope: .view)
                let (_, activeToken) = try store.add(name: "Active fixture", scope: .control)
                stalledHeaders = ["Cookie": "ledge_device=\(stalledToken)"]
                activeHeaders = ["Cookie": "ledge_device=\(activeToken)"]
                let hosts = HostAllowList(port: port, addresses: { ["127.0.0.1"] }, hostnames: { [] })
                let auth = PairedDeviceAuth(devices: store, hosts: hosts, clock: clock, tls: false)
                _ = try await h.registry.add(ListenerSpec(id: "paired-fixture", bind: .hostname("127.0.0.1", port: port), auth: auth))
                let control = try openRequest(port: h.port, path: "/api/events", headers: h.authHeaders)
                try #require(await control.read(until: ": connected", timeout: 2) != nil)
                loopback = control
            }
            let readers = loopback == nil ? 1 : 2
            let stalled = try RawConnection.tcp(port: port)
            var receiveBuffer: Int32 = 4096
            try #require(setsockopt(stalled.fd, SOL_SOCKET, SO_RCVBUF, &receiveBuffer,
                                    socklen_t(MemoryLayout<Int32>.size)) == 0)
            try #require(stalled.send(buildRequest(method: "GET", path: "/api/events",
                                                   host: "127.0.0.1:\(port)", headers: stalledHeaders, bodyLength: nil)))
            let active = try openRequest(port: port, path: "/api/events", headers: activeHeaders)
            try #require(await active.read(until: ": connected", timeout: 2) != nil)
            try #require(await eventually { await h.hub.connectedClients == readers + 1 && clock.sleeperCount == readers + 1 })

            let padding = String(repeating: "x", count: 32 * 1024)
            var advancedDeadline = false
            for n in 0..<160 {
                let marker = "fixture-\(n)-end"
                await h.hub.publish("note", status: .ok, message: nil, data: Note(text: padding + marker))
                try #require(await active.read(until: marker, timeout: 2) != nil)
                if let loopback { try #require(await loopback.read(until: marker, timeout: 2) != nil) }
                if useWriteDeadline {
                    // The two heartbeat waits plus a write that remains suspended.
                    try await Task.sleep(for: .milliseconds(5))
                    if clock.sleeperCount == 3 {
                        clock.advance(by: .seconds(30))
                        advancedDeadline = true
                        break
                    }
                } else if await h.hub.connectedClients == readers {
                    break
                }
            }
            #expect(advancedDeadline == useWriteDeadline)
            #expect(await eventually { await h.hub.connectedClients == readers })
            #expect(await stalled.waitForClose(timeout: 2))
            await h.hub.publish("note", status: .ok, message: nil, data: Note(text: "active-after-stall"))
            #expect(await active.read(until: "active-after-stall", timeout: 2) != nil)
            if let loopback { #expect(await loopback.read(until: "active-after-stall", timeout: 2) != nil) }
            await h.registry.removeAll()
        } catch {
            await h.registry.removeAll()
            throw error
        }
    }

    @Test func testConnectedClientsTracksSSEConnections() async throws {
        let h = try await ServerHarness.start()
        #expect(await h.hub.connectedClients == 0)
        let a = try openRequest(port: h.port, path: "/api/events", headers: h.authHeaders)
        let b = try openRequest(port: h.port, path: "/api/events", headers: h.authHeaders)
        #expect(await eventually { await h.hub.connectedClients == 2 })
        a.close()
        #expect(await eventually { await h.hub.connectedClients == 1 })
        b.close()
        #expect(await eventually { await h.hub.connectedClients == 0 })
    }
}

import Foundation
import Testing
import LedgeProto
@testable import LedgeCore

@Suite struct HubTests {
    struct Note: Codable, Sendable, Equatable { var text: String }

    @Test func testPublishIncrementsRevAndSnapshotContainsSlice() async throws {
        let hub = Hub(paths: try makeTestPaths())
        await hub.publish("note", status: .ok, message: nil, data: Note(text: "a"))
        await hub.publish("note", status: .ok, message: nil, data: Note(text: "b"))
        await hub.publish("timer", status: .loading, message: "starting", data: Optional<Note>.none)

        let snap = await hub.snapshot()
        #expect(snap["note"]?.rev == 2)
        #expect(snap["note"]?.status == .ok)
        #expect(snap["note"]?.data?["text"]?.stringValue == "b")
        #expect(snap["timer"]?.rev == 1)
        #expect(snap["timer"]?.status == .loading)
        #expect(snap["timer"]?.message == "starting")
        #expect(snap["timer"]?.data == nil)
        #expect(snap["system"] == nil)
    }

    @Test func testSubscribeReceivesUpdateInOrder() async throws {
        let hub = Hub(paths: try makeTestPaths())
        let stream = await hub.subscribe()
        for i in 1...3 {
            await hub.publish("note", status: .ok, message: nil, data: Note(text: "v\(i)"))
        }
        var seen: [String] = []
        for await u in stream {
            #expect(u.name == "note")
            seen.append(u.envelope.data?["text"]?.stringValue ?? "?")
            if seen.count == 3 { break }
        }
        #expect(seen == ["v1", "v2", "v3"])
    }

    @Test func testPerformReturnsFirstNonNilServiceResult() async throws {
        let hub = Hub(paths: try makeTestPaths())
        let a = FakeService(name: "a", handles: ["x"], result: Data("{\"from\":\"a\"}".utf8))
        let b = FakeService(name: "b", handles: ["x", "y"], result: Data("{\"from\":\"b\"}".utf8))
        await hub.setServices([a, b])
        let x = try await hub.perform(action: "x", params: Data("{}".utf8))
        let y = try await hub.perform(action: "y", params: Data("{}".utf8))
        #expect(String(decoding: x ?? Data(), as: UTF8.self) == "{\"from\":\"a\"}")
        #expect(String(decoding: y ?? Data(), as: UTF8.self) == "{\"from\":\"b\"}")
        #expect(a.calls.count == 1)
        #expect(b.calls.count == 1)
    }

    @Test func testPerformUnknownActionThrowsNotFound() async throws {
        let hub = Hub(paths: try makeTestPaths())
        await hub.setServices([FakeService(handles: ["x"])])
        do {
            _ = try await hub.perform(action: "nope", params: Data("{}".utf8))
            Issue.record("expected throw")
        } catch let e as LedgeError {
            #expect(e.code == .notFound)
        }
    }

    @Test func testSettingsChangesStreamEmitsOnUpdate() async throws {
        let hub = Hub(paths: try makeTestPaths())
        #expect(await hub.settings() == SettingsSlice.defaults)
        let changes = await hub.settingsChanges()
        var updated = SettingsSlice.defaults
        updated.approvalTimeoutSec = 33
        await hub.updateSettings(updated)
        #expect(await hub.settings().approvalTimeoutSec == 33)
        var got: SettingsSlice?
        for await s in changes { got = s; break }
        #expect(got?.approvalTimeoutSec == 33)
    }

    @Test func testRegisteredAssetProviderIsConsulted() async throws {
        let hub = Hub(paths: try makeTestPaths())
        await hub.registerAsset(kind: "capture") { id in
            id == "a.png" ? AssetData(bytes: Data([1, 2, 3]), contentType: "image/png") : nil
        }
        let hit = await hub.asset(kind: "capture", id: "a.png")
        #expect(hit?.bytes == Data([1, 2, 3]))
        #expect(hit?.contentType == "image/png")
        #expect(await hub.asset(kind: "capture", id: "b.png") == nil)
        #expect(await hub.asset(kind: "icon", id: "a.png") == nil)
    }

    @Test func testConnectedClientsCounter() async throws {
        let hub = Hub(paths: try makeTestPaths())
        #expect(await hub.connectedClients == 0)
        await hub.clientConnected()
        await hub.clientConnected()
        await hub.clientDisconnected()
        #expect(await hub.connectedClients == 1)
        await hub.clientDisconnected()
        await hub.clientDisconnected()
        #expect(await hub.connectedClients == 0)
    }

    @Test func connectedDevicesCountsEachDeviceOnce() async throws {
        let hub = Hub(paths: try makeTestPaths())
        await hub.clientConnected()                               // the Mac window
        await hub.clientConnected(remote: true, device: "ipad")
        await hub.clientConnected(remote: true, device: "ipad")   // reconnect overlap
        await hub.clientConnected(device: "wall")                 // view only
        #expect(await hub.connectedDevices == ConnectedDevices(control: 1, view: 1))
        await hub.clientDisconnected(remote: true, device: "ipad")
        #expect(await hub.connectedDevices == ConnectedDevices(control: 1, view: 1))
        await hub.clientDisconnected(remote: true, device: "ipad")
        #expect(await hub.connectedDevices == ConnectedDevices(control: 0, view: 1))
    }

    @Test func onlyRemoteClientsAreCountedAsRemote() async throws {
        let hub = Hub(paths: try makeTestPaths())
        await hub.clientConnected()
        #expect(await hub.remoteClients == 0)
        await hub.clientConnected(remote: true)
        #expect(await hub.remoteClients == 1)
        #expect(await hub.connectedClients == 2)
        await hub.clientDisconnected(remote: true)
        #expect(await hub.remoteClients == 0)
        #expect(await hub.connectedClients == 1)
    }
}

import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeServer

@Suite struct LANRevokeStreamTests {
    @Test func anEventStreamFromAPairedDeviceIsRemote() async throws {
        let h = try await ServerHarness.start()
        do {
            let local = try openRequest(port: h.port, path: "/api/events", headers: h.authHeaders)
            defer { local.close() }
            #expect(await eventually { await h.hub.connectedClients == 1 })
            #expect(await h.hub.remoteClients == 0)

            let port = try reserveLoopbackPort()
            let clock = SystemClock()
            let store = DeviceStore(file: h.parentDir.appendingPathComponent("devices.json"), clock: clock, onRevoke: { _ in })
            let (_, token) = try store.add(name: "tablet", scope: .control)
            let (_, viewToken) = try store.add(name: "viewer", scope: .view)
            let hosts = HostAllowList(port: port, addresses: { ["127.0.0.1"] }, hostnames: { [] })
            let auth = PairedDeviceAuth(devices: store, hosts: hosts, clock: clock, tls: false)
            _ = try await h.registry.add(ListenerSpec(id: "tablet", bind: .hostname("127.0.0.1", port: port), auth: auth))
            let viewer = try openRequest(port: port, path: "/api/events", host: "127.0.0.1:\(port)",
                                         headers: ["Cookie": "ledge_device=\(viewToken)"])
            defer { viewer.close() }
            #expect(await eventually { await h.hub.connectedClients == 2 })
            #expect(await h.hub.remoteClients == 0)
            #expect(await h.hub.connectedDevices == ConnectedDevices(control: 0, view: 1))

            let remote = try openRequest(port: port, path: "/api/events", host: "127.0.0.1:\(port)",
                                         headers: ["Cookie": "ledge_device=\(token)"])
            #expect(await eventually { await h.hub.remoteClients == 1 })
            #expect(await h.hub.connectedDevices == ConnectedDevices(control: 1, view: 1))
            remote.close()
            #expect(await eventually { await h.hub.remoteClients == 0 })
            #expect(await h.hub.connectedDevices == ConnectedDevices(control: 0, view: 1))
            #expect(await h.hub.connectedClients == 2)
        } catch {
            await h.registry.removeAll()
            throw error
        }
        await h.registry.removeAll()
    }

    @Test func testRevokeClosesThatDevicesSSEWithin1s() async throws {
        let clock = SystemClock()
        let hub = Hub(paths: try makeTestPaths(), clock: clock)
        let port = try reserveLoopbackPort()
        var s = SettingsSlice.defaults
        s.ui.mode = .network
        s.lan.port = port
        s.lan.hostnames = ["127.0.0.1"]
        await hub.updateSettings(s)

        let registry = ListenerRegistry(hub: hub, token: nil, uiDir: nil, clock: clock, logger: NullLogger())
        let dir = try makeTempDir("revoke-sse")
        let store = DeviceStore(file: dir.appendingPathComponent("devices.json"), clock: clock) { id in
            Task { await registry.closeStreams { if case .device(let pid, _) = $0 { return pid == id }; return false } }
        }
        let (devA, tokA) = try store.add(name: "A", scope: .control)
        let (_, tokB) = try store.add(name: "B", scope: .view)
        let allow = HostAllowList(port: port, addresses: { ["127.0.0.1"] }, hostnames: { [] })
        let auth = PairedDeviceAuth(devices: store, hosts: allow, clock: clock, tls: false)
        _ = try await registry.add(ListenerSpec(id: "lan-loop", bind: .hostname("127.0.0.1", port: port), auth: auth))

        do {
            let streamA = try openRequest(port: port, path: "/api/events", host: "127.0.0.1:\(port)", headers: ["Cookie": "ledge_device=\(tokA)"])
            let streamB = try openRequest(port: port, path: "/api/events", host: "127.0.0.1:\(port)", headers: ["Cookie": "ledge_device=\(tokB)"])
            #expect(await eventually { await hub.connectedClients == 2 })

            let t0 = Date()
            try store.revoke(id: devA.id)
            let closed = await streamA.waitForClose(timeout: 1.0)
            #expect(closed)
            #expect(Date().timeIntervalSince(t0) <= 1.0)

            await hub.publish("note", status: .ok, message: nil, data: Note(text: "alive-for-b"))
            let receivedB = await streamB.read(until: "alive-for-b", timeout: 3.0)
            #expect(receivedB != nil)

            let rA = try await httpRequest(port: port, path: "/api/snapshot", host: "127.0.0.1:\(port)", headers: ["Cookie": "ledge_device=\(tokA)"])
            #expect(rA.status == 401)
            withExtendedLifetime(streamB) {}
            await registry.removeAll()
        } catch {
            await registry.removeAll()
            throw error
        }
    }

    @Test func testWindowModeClosesAllStreams() async throws {
        let clock = SystemClock()
        let hub = Hub(paths: try makeTestPaths(), clock: clock)
        let port = try reserveLoopbackPort()
        let registry = ListenerRegistry(hub: hub, token: nil, uiDir: nil, clock: clock, logger: NullLogger())
        let dir = try makeTempDir("window-sse")
        let store = DeviceStore(file: dir.appendingPathComponent("devices.json"), clock: clock, onRevoke: { _ in })
        let (_, tok) = try store.add(name: "A", scope: .control)
        let allow = HostAllowList(port: port, addresses: { ["127.0.0.1"] }, hostnames: { [] })
        let auth = PairedDeviceAuth(devices: store, hosts: allow, clock: clock, tls: false)
        _ = try await registry.add(ListenerSpec(id: "lan-loop", bind: .hostname("127.0.0.1", port: port), auth: auth))

        do {
            let stream = try openRequest(port: port, path: "/api/events", host: "127.0.0.1:\(port)", headers: ["Cookie": "ledge_device=\(tok)"])
            #expect(await eventually { await hub.connectedClients == 1 })

            let t0 = Date()
            await registry.remove("lan-loop")
            let closed = await stream.waitForClose(timeout: 2.0)
            #expect(closed)
            #expect(Date().timeIntervalSince(t0) < 2.0)
            #expect(await eventually { await hub.connectedClients == 0 })
            await registry.removeAll()
        } catch {
            await registry.removeAll()
            throw error
        }
    }

    @Test func aStreamRegisteredAfterRevocationIsClosedAtOnce() {
        let streams = StreamRegistry(), closed = LockedBox(false), other = LockedBox(false)
        streams.revoke(deviceId: "d1")
        streams.register(id: UUID(), listenerId: "lan", principal: .device(id: "d1", scope: .control)) { closed.value = true }
        streams.register(id: UUID(), listenerId: "lan", principal: .device(id: "d2", scope: .control)) { other.value = true }
        #expect(closed.value)
        #expect(!other.value)
    }
}

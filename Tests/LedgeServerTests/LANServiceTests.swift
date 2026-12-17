import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeServer

@Suite struct LANServiceTests {
    private final class FakeRegistry: ListenerManaging, @unchecked Sendable {
        enum Op: Equatable, Sendable {
            case add(id: String, bindDesc: String, hasTLS: Bool)
            case remove(id: String)
        }
        private let lock = NSLock()
        private var _specs: [String: ListenerSpec] = [:]
        private var _ops: [Op] = []
        private var _closedCount = 0
        var portToReturn: Int = 47822

        var specs: [String: ListenerSpec] { lock.withLock { _specs } }
        var ops: [Op] { lock.withLock { _ops } }
        var closedCount: Int { lock.withLock { _closedCount } }

        @discardableResult
        func add(_ s: ListenerSpec) async throws -> Int {
            lock.withLock {
                _specs[s.id] = s
                _ops.append(.add(id: s.id, bindDesc: String(describing: s.bind), hasTLS: s.tls != nil))
            }
            return portToReturn
        }

        func remove(_ id: String) async {
            lock.withLock {
                _specs.removeValue(forKey: id)
                _ops.append(.remove(id: id))
            }
        }

        func closeStreams(where match: @Sendable (Principal) -> Bool) async {
            lock.withLock { _closedCount += 1 }
        }

        func revokeStreams(deviceId: String) async {
            lock.withLock { _closedCount += 1 }
        }
    }

    private final class FakeInterfaces: InterfaceEnumerating, @unchecked Sendable {
        private let lock = NSLock()
        private var _list: [LANInterface]
        init(_ list: [LANInterface]) { _list = list }
        var list: [LANInterface] {
            get { lock.withLock { _list } }
            set { lock.withLock { _list = newValue } }
        }
        func current() -> [LANInterface] { list }
    }

    private final class FakePathMonitor: PathMonitoring, @unchecked Sendable {
        private let stream: AsyncStream<Void>
        private let cont: AsyncStream<Void>.Continuation
        init() {
            let (s, c) = AsyncStream<Void>.makeStream()
            stream = s
            cont = c
        }
        func changes() -> AsyncStream<Void> { stream }
        func trigger() { cont.yield(()) }
    }

    private func decodeLanSlice(from hub: Hub) async throws -> SliceEnvelope<LanSlice>? {
        guard let env = await hub.snapshot()["lan"] else { return nil }
        let data = try JSONEncoder().encode(env)
        return try JSONDecoder().decode(SliceEnvelope<LanSlice>.self, from: data)
    }

    @Test func testWindowModeAddsNoListener() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)])
        let path = FakePathMonitor()
        let hub = Hub(paths: try makeTestPaths(), clock: ManualClock())
        let svc = LANService(registry: reg, interfaces: ifaces, path: path, clock: ManualClock(), hostname: { "ledge-mac" })
        await hub.setServices([svc])
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }

        #expect(reg.ops.isEmpty)
        let slice = try #require(await decodeLanSlice(from: hub))
        #expect(slice.status == .ok)
        #expect(slice.data?.enabled == false)
    }

    @Test func testNetworkModeAddsOneListenerPerEligibleAddress() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([
            LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4),
            LANInterface(name: "utun3", address: "100.64.0.2", family: .ipv4),
            LANInterface(name: "en1", address: "8.8.8.8", family: .ipv4)
        ])
        let path = FakePathMonitor()
        let hub = Hub(paths: try makeTestPaths(), clock: ManualClock())
        var s = SettingsSlice.defaults
        s.ui.mode = .network
        s.lan.port = 48000
        await hub.updateSettings(s)

        reg.portToReturn = 48000
        let svc = LANService(registry: reg, interfaces: ifaces, path: path, clock: ManualClock(), hostname: { "ledge-mac" })
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }

        #expect(Set(reg.specs.keys) == ["lan-192.168.1.20", "lan-100.64.0.2"])
        #expect(reg.specs["lan-192.168.1.20"]?.bind == .hostname("192.168.1.20", port: 48000))
        #expect(reg.specs["lan-100.64.0.2"]?.bind == .hostname("100.64.0.2", port: 48000))
    }

    @Test func testModeSwitchWindowNetworkBothWindow() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)])
        let path = FakePathMonitor()
        let hub = Hub(paths: try makeTestPaths(), clock: ManualClock())
        let svc = LANService(registry: reg, interfaces: ifaces, path: path, clock: ManualClock(), hostname: { "ledge-mac" })
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }
        #expect(reg.specs.isEmpty)

        var s = SettingsSlice.defaults
        s.ui.mode = .network
        await hub.updateSettings(s)
        #expect(await eventually { reg.specs.count == 1 })
        let opsAfterNetwork = reg.ops.count

        s.ui.mode = .both
        await hub.updateSettings(s)
        try await Task.sleep(for: .milliseconds(50))
        #expect(reg.specs.count == 1)
        #expect(reg.ops.count == opsAfterNetwork) // no-op on both

        s.ui.mode = .window
        await hub.updateSettings(s)
        #expect(await eventually { reg.specs.isEmpty })
        #expect(reg.closedCount >= 1)
    }

    @Test func testPathChangeAddsNewAndRemovesGoneAddress() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)])
        let path = FakePathMonitor()
        let hub = Hub(paths: try makeTestPaths(), clock: ManualClock())
        var s = SettingsSlice.defaults
        s.ui.mode = .network
        await hub.updateSettings(s)

        let svc = LANService(registry: reg, interfaces: ifaces, path: path, clock: ManualClock(), hostname: { "ledge-mac" })
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }
        #expect(Set(reg.specs.keys) == ["lan-192.168.1.20"])

        ifaces.list = [LANInterface(name: "utun3", address: "100.64.0.9", family: .ipv4)]
        path.trigger()
        #expect(await eventually { Set(reg.specs.keys) == ["lan-100.64.0.9"] })
        #expect(reg.ops.contains(.remove(id: "lan-192.168.1.20")))
    }

    @Test func testPortChangeRebindsAll() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)])
        let path = FakePathMonitor()
        let hub = Hub(paths: try makeTestPaths(), clock: ManualClock())
        var s = SettingsSlice.defaults
        s.ui.mode = .network
        s.lan.port = 47822
        await hub.updateSettings(s)

        let svc = LANService(registry: reg, interfaces: ifaces, path: path, clock: ManualClock(), hostname: { "ledge-mac" })
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }

        reg.portToReturn = 49000
        s.lan.port = 49000
        await hub.updateSettings(s)
        #expect(await eventually {
            reg.ops.contains(.remove(id: "lan-192.168.1.20")) &&
            reg.specs["lan-192.168.1.20"]?.bind == .hostname("192.168.1.20", port: 49000)
        })
    }

    @Test func testNeverListensOnIneligibleAddress() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([])
        let path = FakePathMonitor()
        let hub = Hub(paths: try makeTestPaths(), clock: ManualClock())
        var s = SettingsSlice.defaults
        s.ui.mode = .network
        await hub.updateSettings(s)

        let svc = LANService(registry: reg, interfaces: ifaces, path: path, clock: ManualClock(), hostname: { "ledge-mac" })
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }

        let pool = [
            LANInterface(name: "lo0", address: "127.0.0.1", family: .ipv4),
            LANInterface(name: "awdl0", address: "169.254.1.2", family: .ipv4),
            LANInterface(name: "llw0", address: "fd00::1", family: .ipv6),
            LANInterface(name: "en0", address: "8.8.8.8", family: .ipv4),
            LANInterface(name: "en0", address: "0.0.0.0", family: .ipv4),
            LANInterface(name: "en0", address: "fe80::1", family: .ipv6),
            LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4),
            LANInterface(name: "utun3", address: "100.64.1.2", family: .ipv4),
            LANInterface(name: "en2", address: "172.16.5.4", family: .ipv4),
            LANInterface(name: "en3", address: "10.1.2.3", family: .ipv4),
            LANInterface(name: "en4", address: "fd12::1", family: .ipv6)
        ]

        for step in 0..<20 {
            var subset: [LANInterface] = []
            for idx in 0..<25 {
                subset.append(pool[(step * 7 + idx) % pool.count])
            }
            ifaces.list = subset
            path.trigger()
            try await Task.sleep(for: .milliseconds(5))
        }

        for op in reg.ops {
            if case .add(let id, _, _) = op {
                let host = String(id.dropFirst("lan-".count))
                #expect(InterfaceSelector.isPrivate(host), "bound ineligible host \(host)")
            }
        }
    }

    @Test func testPublishesLanSlice() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)])
        let path = FakePathMonitor()
        let hub = Hub(paths: try makeTestPaths(), clock: ManualClock())
        var s = SettingsSlice.defaults
        s.ui.mode = .network
        await hub.updateSettings(s)

        let svc = LANService(
            registry: reg, interfaces: ifaces, path: path, clock: ManualClock(),
            hostname: { "ledge-mac" }, policy: LANPolicy(pairingHost: .hostnameThenIP)
        )
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }

        let slice = try #require(await decodeLanSlice(from: hub)?.data)
        #expect(slice.enabled == true)
        #expect(slice.port == 47822)
        #expect(slice.tls == false)
        #expect(slice.urls == ["http://ledge-mac.local:47822", "http://192.168.1.20:47822"])
        #expect(slice.devices == [])

        let reg2 = FakeRegistry()
        let hub2 = Hub(paths: try makeTestPaths(), clock: ManualClock())
        await hub2.updateSettings(s)
        let svc2 = LANService(
            registry: reg2, interfaces: ifaces, path: FakePathMonitor(), clock: ManualClock(),
            hostname: { "ledge-mac" }, policy: LANPolicy(pairingHost: .ip)
        )
        await svc2.start(hub: hub2)
        defer { Task { await svc2.stop() } }
        let slice2 = try #require(await decodeLanSlice(from: hub2)?.data)
        #expect(slice2.urls == ["http://192.168.1.20:47822", "http://ledge-mac.local:47822"])
    }

    @Test func testPairingStartAndCancelUpdateSliceAndReturnOffer() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)])
        let hub = Hub(paths: try makeTestPaths(), clock: ManualClock())
        var s = SettingsSlice.defaults
        s.ui.mode = .network
        await hub.updateSettings(s)

        let svc = LANService(registry: reg, interfaces: ifaces, path: FakePathMonitor(), clock: ManualClock(), hostname: { "ledge-mac" })
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }

        let resData = try #require(try await svc.handle(action: "lan.pairing.start", params: Data("{\"scope\":\"control\"}".utf8)))
        let result = try JSONDecoder().decode(LanPairingStartResult.self, from: resData)
        #expect(result.code.count == 6)
        #expect(result.url == "http://ledge-mac.local:47822/pair?c=\(result.code)")

        let qrAsset = try #require(await hub.asset(kind: "qr", id: result.qrAssetId))
        #expect(qrAsset.contentType == "image/png")
        #expect(Array(qrAsset.bytes.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])

        let sliceWithOffer = try #require(await decodeLanSlice(from: hub)?.data)
        #expect(sliceWithOffer.pairing?.code == result.code)
        #expect(sliceWithOffer.pairing?.qrAssetId == result.qrAssetId)

        _ = try await svc.handle(action: "lan.pairing.cancel", params: Data("{}".utf8))
        let sliceAfterCancel = try #require(await decodeLanSlice(from: hub)?.data)
        #expect(sliceAfterCancel.pairing == nil)
        #expect(await hub.asset(kind: "qr", id: result.qrAssetId) == nil)
    }

    @Test func testDeviceRevokeRenameActions() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)])
        let paths = try makeTestPaths()
        let hub = Hub(paths: paths, clock: ManualClock())
        var s = SettingsSlice.defaults
        s.ui.mode = .network
        await hub.updateSettings(s)

        let svc = LANService(registry: reg, interfaces: ifaces, path: FakePathMonitor(), clock: ManualClock(), hostname: { "ledge-mac" })
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }

        let startData = try #require(try await svc.handle(action: "lan.pairing.start", params: Data("{\"scope\":\"control\"}".utf8)))
        let startRes = try JSONDecoder().decode(LanPairingStartResult.self, from: startData)

        // Pair via the mounted extraRoutes on the FakeRegistry spec!
        let spec = try #require(reg.specs["lan-192.168.1.20"])
        _ = spec
        let dev = try await svc.redeemForTesting(code: startRes.code, ip: "192.168.1.50", deviceName: "Old iPad")

        _ = try await svc.handle(action: "lan.device.rename", params: Data("{\"id\":\"\(dev.id)\",\"name\":\"New iPad\"}".utf8))
        var slice = try #require(await decodeLanSlice(from: hub)?.data)
        #expect(slice.devices?.first?.name == "New iPad")

        _ = try await svc.handle(action: "lan.device.revoke", params: Data("{\"id\":\"\(dev.id)\"}".utf8))
        slice = try #require(await decodeLanSlice(from: hub)?.data)
        #expect(slice.devices?.isEmpty == true)
        #expect(reg.closedCount >= 1)
    }

    @Test func testUnknownActionReturnsNil() async throws {
        let svc = LANService(registry: FakeRegistry(), interfaces: FakeInterfaces([]), path: FakePathMonitor())
        let res = try await svc.handle(action: "note.set", params: Data("{}".utf8))
        #expect(res == nil)
    }

    @Test func testPairingStartWhileModeWindowIsInvalidState() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)])
        let hub = Hub(paths: try makeTestPaths(), clock: ManualClock())
        let svc = LANService(registry: reg, interfaces: ifaces, path: FakePathMonitor(), clock: ManualClock(), hostname: { "ledge-mac" })
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }

        do {
            _ = try await svc.handle(action: "lan.pairing.start", params: Data("{\"scope\":\"control\"}".utf8))
            Issue.record("expected invalidState")
        } catch let e as LedgeError {
            #expect(e.code == .invalidState)
        }
    }

    @Test func testBlockedActionsUpdateFromSettings() async throws {
        let reg = FakeRegistry()
        let ifaces = FakeInterfaces([LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)])
        let hub = Hub(paths: try makeTestPaths(), clock: ManualClock())
        var s = SettingsSlice.defaults
        s.ui.mode = .network
        s.lan.blockedActions = ["proc.terminate"]
        await hub.updateSettings(s)

        let svc = LANService(registry: reg, interfaces: ifaces, path: FakePathMonitor(), clock: ManualClock(), hostname: { "ledge-mac" })
        await svc.start(hub: hub)
        defer { Task { await svc.stop() } }

        let spec = try #require(reg.specs["lan-192.168.1.20"])
        let p = Principal.device(id: "d1", scope: .control)
        #expect(!spec.auth.allows(action: "proc.terminate", principal: p))
        #expect(spec.auth.allows(action: "timer.start", principal: p))

        s.lan.blockedActions = ["timer.start"]
        await hub.updateSettings(s)
        #expect(await eventually { spec.auth.allows(action: "proc.terminate", principal: p) && !spec.auth.allows(action: "timer.start", principal: p) })
    }
}

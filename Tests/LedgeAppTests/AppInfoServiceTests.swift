import Foundation
import LedgeCore
import LedgeProto
import Testing
@testable import LedgeApp

@Suite struct AppInfoServiceTests {
    @Test func publishesVersionPortAndDisplayName() async {
        let hub = testHub()
        let service = AppInfoService(version: "test-version", port: 43210, displayName: "Test Ledge")
        await service.start(hub: hub)
        var expected = AppInfoSlice(version: "test-version", port: 43210, displayName: "Test Ledge", connectedClients: 0)
        expected.connectedDevices = ConnectedDevices(control: 0, view: 0)
        #expect(await eventually { await hub.snapshot()["appinfo"]?.decoded(AppInfoSlice.self) == expected })
        await service.stop()
    }

    @Test func viewOnlyDevicesReceiveHookChangesWithoutReconnecting() async throws {
        let hub = testHub()
        let clock = ManualClock()
        await hub.clientConnected(remote: false)
        await hub.updateSettings(SettingsSlice(ui: SettingsUI(mode: .both)))
        let service = AppInfoService(clock: clock, agentConnections: {
            ["codex": await hub.settings().approvalTimeoutSec == 50]
        })
        await service.start(hub: hub)
        try #require(await eventually {
            await hub.snapshot()["appinfo"]?.decoded(AppInfoSlice.self)?.agentConnections == ["codex": true] && clock.sleeperCount == 1
        })
        await hub.updateSettings(SettingsSlice(approvalTimeoutSec: 60, ui: SettingsUI(mode: .both)))
        clock.advance(by: .seconds(1))
        try #require(await eventually {
            await hub.snapshot()["appinfo"]?.decoded(AppInfoSlice.self)?.agentConnections == ["codex": false] && clock.sleeperCount == 1
        })
        await hub.updateSettings(.defaults)
        clock.advance(by: .seconds(1))
        #expect(await eventually { await hub.snapshot()["appinfo"]?.decoded(AppInfoSlice.self)?.agentConnections == nil })
        await service.stop()
    }

    @Test func connectedClientsMirrorsHub() async throws {
        let hub = testHub()
        let clock = ManualClock()
        let service = AppInfoService(clock: clock)
        await hub.clientConnected()
        await hub.clientConnected()
        await service.start(hub: hub)
        try #require(await eventually {
            await hub.snapshot()["appinfo"]?.decoded(AppInfoSlice.self)?.connectedClients == 2 && clock.sleeperCount == 1
        })
        await hub.clientDisconnected()
        clock.advance(by: .seconds(1))
        #expect(await eventually { await hub.snapshot()["appinfo"]?.decoded(AppInfoSlice.self)?.connectedClients == 1 })
        await service.stop()
    }
}

func testHub() -> Hub {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-app-test-\(UUID())")
    return Hub(paths: Paths.fromEnvironment(["LEDGE_HOME": root.path]))
}

func eventually(timeout: Duration = .seconds(1), _ check: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await check() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

extension SliceEnvelope where T == JSONValue {
    func decoded<Value: Decodable>(_ type: Value.Type) -> Value? {
        guard let data, let json = try? JSONEncoder().encode(data) else { return nil }
        return try? JSONDecoder().decode(type, from: json)
    }
}

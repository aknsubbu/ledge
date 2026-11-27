import Foundation
import LedgeCore
import LedgeProto
import Testing
@testable import LedgeSystem

struct PowerServiceTests {
    @Test func testAcCharging() {
        #expect(PowerMapper.map([PowerFixtures.acCharging])
            == PowerSlice(percent: 62, source: .ac, charging: true, minutesRemaining: 85))
    }

    @Test func testBatteryDischarging() {
        #expect(PowerMapper.map([PowerFixtures.discharging41])
            == PowerSlice(percent: 41, source: .battery, charging: false, minutesRemaining: 200))
    }

    @Test func testTimeMinusOneIsNil() {
        let slice = PowerMapper.map([PowerFixtures.dischargingUnknownTime])
        #expect(slice?.minutesRemaining == nil)
        #expect(slice?.percent == 41)
    }

    @Test func testFullyCharged() {
        #expect(PowerMapper.map([PowerFixtures.fullyCharged])
            == PowerSlice(percent: 100, source: .ac, charging: false, minutesRemaining: nil))
    }

    @Test func testNonInternalBatteryEntriesAreIgnored() {
        #expect(PowerMapper.map([PowerFixtures.ups]) == nil)
    }

    @Test func testDesktopNoBatteryIsUnavailable() async {
        let clock = ManualClock()
        let hub = makePowerHub(clock: clock)
        let service = PowerService(source: FakePowerSource([]), clock: clock)
        await service.attach(hub: hub)
        await service.refresh()
        let env = await hub.snapshot()["power"]
        #expect(env?.status == .unavailable)
        #expect(env?.message == "No battery")
        #expect(env?.data == nil)
    }

    @Test func testChangeCallbackRepublishesImmediately() async {
        let clock = ManualClock()
        let source = FakePowerSource([PowerFixtures.discharging41])
        let hub = makePowerHub(clock: clock)
        let service = PowerService(source: source, clock: clock)
        await service.start(hub: hub)
        await waitUntil { await currentPower(hub) != nil }
        source.set([PowerFixtures.acCharging])
        source.fire()
        await waitUntil { await currentPower(hub)?.percent == 62 }
        #expect(await currentPower(hub) == PowerSlice(percent: 62, source: .ac, charging: true, minutesRemaining: 85))
        await service.stop()
    }

    @Test func testSixtySecondFallbackTick() async {
        let clock = ManualClock()
        let source = FakePowerSource([PowerFixtures.discharging41])
        let hub = makePowerHub(clock: clock)
        let service = PowerService(source: source, clock: clock)
        await service.start(hub: hub)
        await waitUntil { clock.sleeperCount == 1 && source.readCount >= 1 }
        let revBefore = await hub.snapshot()["power"]?.rev
        clock.advance(by: .seconds(60))
        await waitUntil { clock.sleeperCount == 1 && source.readCount >= 2 }
        #expect(source.readCount >= 2)
        #expect(await hub.snapshot()["power"]?.rev == revBefore)
        await service.stop()
    }

    @Test func testObserverTokenReleasedOnStop() async {
        let clock = ManualClock()
        let source = FakePowerSource([PowerFixtures.discharging41])
        let hub = makePowerHub(clock: clock)
        let service = PowerService(source: source, clock: clock)
        await service.start(hub: hub)
        #expect(source.observeCount == 1)
        await service.stop()
        await waitUntil { source.tokenReleased }
        #expect(source.tokenReleased)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
    func testLiveReadsRealPowerSources() {
        // Must not crash; on a desktop Mac the mapper returns nil.
        _ = PowerMapper.map(IOKitPowerSourceReader().sources())
    }
}

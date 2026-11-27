import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeSystem

private func ticks(_ u: UInt32, _ s: UInt32, _ i: UInt32, _ n: UInt32) -> CoreTicks {
    CoreTicks(user: u, system: s, idle: i, nice: n)
}

private func waitForSleeper(_ clock: ManualClock) async {
    for _ in 0..<200_000 {
        if clock.sleeperCount >= 1 { return }
        await Task.yield()
    }
}

@Suite struct SystemStatsTests {
    // MARK: pure math

    struct CpuCase: Sendable {
        let prev: CoreTicks, cur: CoreTicks, expected: Double
    }
    static let cpuCases: [CpuCase] = [
        CpuCase(prev: CoreTicks(user: 100, system: 100, idle: 800, nice: 0), cur: CoreTicks(user: 200, system: 150, idle: 850, nice: 0), expected: 75.0),
        CpuCase(prev: CoreTicks(user: 0, system: 0, idle: 0, nice: 0), cur: CoreTicks(user: 0, system: 0, idle: 100, nice: 0), expected: 0.0),
        CpuCase(prev: CoreTicks(user: 0, system: 0, idle: 0, nice: 0), cur: CoreTicks(user: 100, system: 0, idle: 0, nice: 0), expected: 100.0),
        CpuCase(prev: CoreTicks(user: 0, system: 0, idle: 0, nice: 0), cur: CoreTicks(user: 0, system: 0, idle: 50, nice: 50), expected: 50.0),
        CpuCase(prev: CoreTicks(user: UInt32.max - 9, system: 0, idle: 0, nice: 0), cur: CoreTicks(user: 40, system: 0, idle: 50, nice: 0), expected: 50.0),
    ]

    @Test(arguments: cpuCases)
    func testCpuPercentTable(_ c: CpuCase) {
        let usage = SystemStatsMath.cpuUsage(prev: [c.prev], cur: [c.cur])
        #expect(usage?.perCore == [c.expected])
        #expect(usage?.total == c.expected)
    }

    @Test func testCpuTotalIsTickWeightedNotMeanOfPercentages() {
        let prev = [ticks(0, 0, 0, 0), ticks(0, 0, 0, 0)]
        let cur = [ticks(100, 0, 0, 0), ticks(0, 0, 300, 0)]
        let usage = SystemStatsMath.cpuUsage(prev: prev, cur: cur)
        #expect(usage?.total == 25.0)
        #expect(usage?.perCore == [100.0, 0.0])
    }

    @Test func testZeroTickDeltaOrCoreCountChangeYieldsNoSample() {
        #expect(SystemStatsMath.cpuUsage(prev: [ticks(1, 1, 1, 1)], cur: [ticks(1, 1, 1, 1)]) == nil)
        #expect(SystemStatsMath.cpuUsage(prev: [ticks(0, 0, 0, 0)], cur: [ticks(0, 0, 0, 0), ticks(0, 0, 0, 0)]) == nil)
        #expect(SystemStatsMath.cpuUsage(prev: [], cur: []) == nil)
    }

    @Test func testMemUsedFormula() async throws {
        #expect(SystemStatsMath.memUsedBytes(vmSample) == 28_672_000)
        let rig = try await makeRig()
        await rig.step(); await rig.step()
        let s = try #require(await rig.slice()?.data)
        #expect(s.mem.usedBytes == 28_672_000)
        #expect(s.mem.totalBytes == 17_179_869_184)
    }

    @Test(arguments: [(Int32(1), PressureLevel.normal), (2, .warn), (4, .critical), (0, .normal), (3, .normal), (8, .normal)])
    func testPressureMapping(_ raw: Int32, _ expected: PressureLevel) async throws {
        #expect(SystemStatsMath.pressure(raw: raw) ?? .normal == expected)
        let rig = try await makeRig(pressure: [.success(raw)])
        await rig.step(); await rig.step(); await rig.step()   // mem+pressure are read on ticks 0 and 2
        let s = try #require(await rig.slice()?.data)
        #expect(s.mem.pressure == expected)
        let unknown = ![1, 2, 4].contains(raw)
        let lines = rig.log.lines.filter { $0.contains("level \(raw)") }
        #expect(lines.count == (unknown ? 1 : 0))
    }

    @Test func testNetBpsWithUInt32Wrap() throws {
        let prev = ["en0": NetCounters(rx: 0xFFFF_FF00, tx: 10)]
        let cur = ["en0": NetCounters(rx: 0x100, tx: 10 &+ 2048)]
        let bps = try #require(SystemStatsMath.netBps(prev: prev, cur: cur, elapsed: 1))
        #expect(bps.down == 512)
        #expect(bps.up == 2048)
    }

    @Test func testNetInterfaceRemovalIgnored() throws {
        let prev = ["en0": NetCounters(rx: 1000, tx: 0), "en1": NetCounters(rx: 5000, tx: 0)]
        let cur = ["en0": NetCounters(rx: 3000, tx: 0)]
        #expect(SystemStatsMath.netBps(prev: prev, cur: cur, elapsed: 1)?.down == 2000)
        // an interface that is new in `cur` contributes 0 on first sight
        let grown = ["en0": NetCounters(rx: 3000, tx: 0), "en5": NetCounters(rx: 9_999_999, tx: 9_999_999)]
        #expect(SystemStatsMath.netBps(prev: cur, cur: grown, elapsed: 1)?.down == 0)
        #expect(SystemStatsMath.netBps(prev: prev, cur: cur, elapsed: 0) == nil)
        #expect(SystemStatsMath.netBps(prev: prev, cur: cur, elapsed: -1) == nil)
    }

    @Test(arguments: [
        ("lo0", UInt32(IFF_UP), false), ("awdl0", UInt32(IFF_UP), false), ("llw0", UInt32(IFF_UP), false),
        ("utun3", UInt32(IFF_UP), false), ("bridge100", UInt32(IFF_UP), false),
        ("en0", UInt32(IFF_UP), true), ("en1", UInt32(0), false),
    ])
    func testInterfaceFilter(_ name: String, _ flags: UInt32, _ accepted: Bool) {
        #expect(NetInterfaceFilter.accepts(name: name, flags: flags) == accepted)
    }

    @Test func testDiskBucketIs100MiB() {
        func slice(free: Int) -> SystemSlice {
            SystemSlice(cpu: SystemCpu(pct: 0, perCore: [0]), mem: SystemMem(usedBytes: 0, totalBytes: 1, pressure: .normal),
                        disk: SystemDisk(freeBytes: free, totalBytes: free * 2), net: SystemNet(downBps: 0, upBps: 0), cores: 1)
        }
        let base = 50 * 1_073_741_824
        let mib = 1_048_576
        #expect(SystemStatsMath.bucket(slice(free: base)) == SystemStatsMath.bucket(slice(free: base + 30 * mib)))
        #expect(SystemStatsMath.bucket(slice(free: base)) != SystemStatsMath.bucket(slice(free: base + 100 * mib)))
    }

    // MARK: service

    @Test func testFirstSampleYieldsLoadingNotZero() async throws {
        let rig = try await makeRig()
        await rig.step()
        var got = try #require(await rig.slice())
        #expect(got.env.status == .loading)
        #expect(got.env.data == nil)
        await rig.step()
        got = try #require(await rig.slice())
        #expect(got.env.status == .ok)
        #expect(got.data?.cores == 1)
        #expect(got.data?.cpu.pct == 40.0)
        #expect(got.data?.net.downBps == 0)
    }

    @Test func testPublishOnlyWhenRoundedValueChanges() async throws {
        // cpu: 40.2 -> 40.4 (same 1% bucket) -> 41.0
        var rig = try await makeRig(cpu: cumulativeTicks(busyPerSample: [402, 404, 410]).map { .success($0) })
        await rig.step(); await rig.step()
        let r1 = try #require(await rig.slice()).env.rev
        await rig.step()
        #expect(try #require(await rig.slice()).env.rev == r1)
        await rig.step()
        #expect(try #require(await rig.slice()).env.rev == r1 + 1)

        // memory (10 MiB bucket, read every 2nd tick): 96 MiB -> 101 MiB (same bucket) -> 111 MiB
        func vm(_ mib: UInt64) -> Result<VMStats, Error> { .success(VMStats(active: mib, wired: 0, compressed: 0, pageSize: 1_048_576)) }
        rig = try await makeRig(cpu: cumulativeTicks(busyPerSample: [400, 400, 400, 400, 400]).map { .success($0) },
                                vm: [vm(96), vm(101), vm(111)])
        for _ in 0..<2 { await rig.step() }
        let m1 = try #require(await rig.slice()).env.rev
        for _ in 0..<2 { await rig.step() }                               // tick 2 reads 101 MiB
        #expect(try #require(await rig.slice()).env.rev == m1)
        for _ in 0..<2 { await rig.step() }                               // tick 4 reads 111 MiB
        #expect(try #require(await rig.slice()).env.rev == m1 + 1)

        // network (1 KiB/s bucket): 2048 -> 2548 (same bucket) -> 3072 B/s
        func net(_ rx: UInt32) -> Result<[String: NetCounters], Error> { .success(["en0": NetCounters(rx: rx, tx: 0)]) }
        rig = try await makeRig(cpu: cumulativeTicks(busyPerSample: [400, 400, 400, 400]).map { .success($0) },
                                net: [net(0), net(2048), net(2048 + 2548), net(2048 + 2548 + 3072)])
        await rig.step(); await rig.step()
        let n1 = try #require(await rig.slice()).env.rev
        await rig.step()
        #expect(try #require(await rig.slice()).env.rev == n1)
        await rig.step()
        #expect(try #require(await rig.slice()).env.rev == n1 + 1)

        // pressure: any change always publishes
        rig = try await makeRig(cpu: cumulativeTicks(busyPerSample: [400, 400]).map { .success($0) },
                                pressure: [.success(1), .success(2)])
        await rig.step(); await rig.step()
        let p1 = try #require(await rig.slice()).env.rev
        await rig.step()
        #expect(try #require(await rig.slice()).env.rev == p1 + 1)
        #expect(try #require(await rig.slice()).data?.mem.pressure == .warn)
    }

    @Test func testCadence() async throws {
        let rig = try await makeRig()
        await rig.service.start(hub: rig.hub)
        await waitForSleeper(rig.clock)
        for _ in 0..<30 {
            rig.clock.advance(by: .seconds(1))
            // the loop sleeper is released by advance; wait until it has sampled and gone back to sleep
            await waitForSleeper(rig.clock)
        }
        #expect(rig.cpu.readCount == 31)
        #expect(rig.net.readCount == 31)
        #expect(rig.vm.readCount == 16)
        #expect(rig.disk.readCount == 2)
        await rig.service.stop()
    }

    @Test func testReaderNeverSucceedsBecomesUnavailable() async throws {
        let rig = try await makeRig(cpu: [.failure(FakeReadError())])
        for _ in 0..<2 { await rig.step() }
        #expect(try #require(await rig.slice()).env.status == .loading)
        await rig.step()
        let got = try #require(await rig.slice())
        #expect(got.env.status == .unavailable)
        #expect(got.env.message == "CPU statistics unavailable")
        #expect(got.env.data == nil)
    }

    @Test func testReaderThatFailsAfterSucceedingKeepsLastGoodValue() async throws {
        var cpu: [Result<[CoreTicks], Error>] = cumulativeTicks(busyPerSample: [400]).map { .success($0) }
        cpu.append(.failure(FakeReadError()))
        let rig = try await makeRig(cpu: cpu)
        for _ in 0..<5 { await rig.step() }
        let got = try #require(await rig.slice())
        #expect(got.env.status == .ok)
        #expect(got.data?.cpu.pct == 40.0)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
    func testLiveReadersPlausible() async throws {
        let cpu = try MachCPUTicksReader().read()
        #expect(cpu.count == ProcessInfo.processInfo.activeProcessorCount)
        #expect(try MachVMStatsReader().totalBytes() > 1_073_741_824)
        #expect([1, 2, 4].contains(try SysctlPressureReader().level()))

        let home = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ss-live-\(UInt32.random(in: 0...0xFFFFFF))", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let hub = Hub(paths: Paths(appSupport: home, dotLedge: home.appendingPathComponent("dot")))
        let service = SystemStatsService()
        await service.attach(hub: hub)
        await service.sample()
        try await Task.sleep(for: .seconds(1.1))
        await service.sample()
        #expect(await hub.snapshot()["system"]?.status == .ok)
    }
}

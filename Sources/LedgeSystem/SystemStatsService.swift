import Foundation
import LedgeCore
import LedgeProto

/// Publishes the `system` slice: CPU (total + per core), memory + pressure, network rate and disk (index 1.2, B1).
public final class SystemStatsService: LedgeService {
    public let name = "system-stats"
    private let sampler: SystemStatsSampler

    public convenience init() {
        self.init(cpu: MachCPUTicksReader(), vm: MachVMStatsReader(), pressure: SysctlPressureReader(),
                  net: GetifaddrsNetReader(), disk: VolumeDiskReader(), clock: SystemClock(), logger: StderrLogger())
    }

    init(cpu: any CPUTicksReading, vm: any VMStatsReading, pressure: any PressureReading, net: any NetCountersReading,
         disk: any DiskReading, clock: any LedgeClock = SystemClock(), logger: any LedgeLogging = NullLogger()) {
        sampler = SystemStatsSampler(cpu: cpu, vm: vm, pressure: pressure, net: net, disk: disk, clock: clock, logger: logger)
    }

    public func start(hub: Hub) async {
        await sampler.attach(hub)
        await sampler.startLoop()
    }

    public func stop() async { await sampler.stopLoop() }
    public func handle(action: String, params: Data) async throws -> Data? { nil }

    // Test seams.
    func attach(hub: Hub) async { await sampler.attach(hub) }
    func sample() async { await sampler.sample() }
}

actor SystemStatsSampler {
    /// Latest good value of one metric group, plus how many reads in a row failed.
    private struct Metric<V> {
        var value: V?
        var failures = 0
        mutating func succeeded(_ v: V?) { failures = 0; if let v { value = v } }
        mutating func failed() { failures += 1 }
        /// Never produced a value and keeps failing: the slice becomes `unavailable`.
        var isDead: Bool { value == nil && failures >= 3 }
    }

    private struct NetRate { var down: Double, up: Double }

    private enum Published: Equatable {
        case loading
        case unavailable(String)
        case ok(SystemStatsMath.Bucket)
    }

    private let cpuReader: any CPUTicksReading
    private let vmReader: any VMStatsReading
    private let pressureReader: any PressureReading
    private let netReader: any NetCountersReading
    private let diskReader: any DiskReading
    private let clock: any LedgeClock
    private let logger: any LedgeLogging

    private var hub: Hub?
    private var loop: Task<Void, Never>?
    private var tick = 0

    private var cpu = Metric<SystemStatsMath.CPUUsage>()
    private var mem = Metric<SystemMem>()
    private var net = Metric<NetRate>()
    private var disk = Metric<SystemDisk>()
    private var prevTicks: [CoreTicks]?
    private var prevNet: (counters: [String: NetCounters], at: Date)?
    private var loggedPressure: Set<Int32> = []
    private var published: Published?

    init(cpu: any CPUTicksReading, vm: any VMStatsReading, pressure: any PressureReading, net: any NetCountersReading,
         disk: any DiskReading, clock: any LedgeClock, logger: any LedgeLogging) {
        cpuReader = cpu; vmReader = vm; pressureReader = pressure; netReader = net; diskReader = disk
        self.clock = clock; self.logger = logger
    }

    func attach(_ hub: Hub) { self.hub = hub }

    func startLoop() {
        guard loop == nil else { return }
        loop = Task { [clock] in
            while !Task.isCancelled {
                await self.sample()
                do { try await clock.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    func stopLoop() {
        loop?.cancel()
        loop = nil
    }

    /// One base tick (1 s): CPU and network every tick, memory + pressure every 2nd, disk every 30th. A group without any
    /// value yet is retried every tick.
    func sample() async {
        let now = clock.now()
        sampleCPU()
        sampleNet(at: now)
        if tick % 2 == 0 || mem.value == nil { sampleMem() }
        if tick % 30 == 0 || disk.value == nil { sampleDisk() }
        tick += 1
        await publishIfChanged()
    }

    private func sampleCPU() {
        do {
            let current = try cpuReader.read()
            cpu.succeeded(nil)
            guard let prev = prevTicks, prev.count == current.count else { prevTicks = current; return }
            // No ticks on some core yet: keep the old baseline so the next delta spans both intervals.
            guard let usage = SystemStatsMath.cpuUsage(prev: prev, cur: current) else { return }
            prevTicks = current
            cpu.succeeded(usage)
        } catch { cpu.failed() }
    }

    private func sampleNet(at now: Date) {
        do {
            let current = try netReader.read()
            net.succeeded(nil)
            defer { if prevNet == nil || now > prevNet!.at { prevNet = (current, now) } }
            guard let prev = prevNet,
                  let bps = SystemStatsMath.netBps(prev: prev.counters, cur: current, elapsed: now.timeIntervalSince(prev.at))
            else { return }
            net.succeeded(NetRate(down: bps.down, up: bps.up))
        } catch { net.failed() }
    }

    private func sampleMem() {
        do {
            let vm = try vmReader.read()
            let total = try vmReader.totalBytes()
            let raw = try pressureReader.level()
            let level = SystemStatsMath.pressure(raw: raw) ?? .normal
            if SystemStatsMath.pressure(raw: raw) == nil, loggedPressure.insert(raw).inserted {
                logger.log(.warn, "unknown memory pressure level \(raw), treating as normal")
            }
            mem.succeeded(SystemMem(usedBytes: Int(SystemStatsMath.memUsedBytes(vm)), totalBytes: Int(total), pressure: level))
        } catch { mem.failed() }
    }

    private func sampleDisk() {
        do {
            let usage = try diskReader.read()
            disk.succeeded(SystemDisk(freeBytes: Int(usage.freeBytes), totalBytes: Int(usage.totalBytes)))
        } catch { disk.failed() }
    }

    private func publishIfChanged() async {
        guard let hub else { return }
        if let dead = firstDeadGroup() {
            let state = Published.unavailable(dead)
            guard state != published else { return }
            published = state
            await hub.publish("system", status: .unavailable, message: dead, data: nil as SystemSlice?)
            return
        }
        guard let cpu = cpu.value, let mem = mem.value, let net = net.value, let disk = disk.value else {
            guard published != .loading else { return }
            published = .loading
            await hub.publish("system", status: .loading, message: nil, data: nil as SystemSlice?)
            return
        }
        let slice = SystemSlice(cpu: SystemCpu(pct: cpu.total, perCore: cpu.perCore), mem: mem, disk: disk,
                                net: SystemNet(downBps: net.down, upBps: net.up), cores: cpu.perCore.count)
        let state = Published.ok(SystemStatsMath.bucket(slice))
        guard state != published else { return }
        published = state
        await hub.publish("system", status: .ok, message: nil, data: slice)
    }

    private func firstDeadGroup() -> String? {
        if cpu.isDead { return "CPU statistics unavailable" }
        if mem.isDead { return "Memory statistics unavailable" }
        if net.isDead { return "Network statistics unavailable" }
        if disk.isDead { return "Disk statistics unavailable" }
        return nil
    }
}

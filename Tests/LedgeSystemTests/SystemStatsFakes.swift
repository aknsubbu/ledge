import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeSystem

/// Scripted reader results: each `next()` pops the next item; the last item repeats once the script is exhausted.
final class Script<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Result<T, Error>]
    private(set) var reads = 0

    init(_ items: [Result<T, Error>]) { self.items = items }
    convenience init(values: [T]) { self.init(values.map { .success($0) }) }

    func next() throws -> T {
        let item: Result<T, Error> = lock.withLock {
            reads += 1
            return items.count > 1 ? items.removeFirst() : items[0]
        }
        return try item.get()
    }
    var readCount: Int { lock.withLock { reads } }
}

struct FakeReadError: Error {}

struct FakeCPU: CPUTicksReading {
    let script: Script<[CoreTicks]>
    func read() throws -> [CoreTicks] { try script.next() }
}

struct FakeVM: VMStatsReading {
    let script: Script<VMStats>
    var memsize: UInt64 = 17_179_869_184
    func read() throws -> VMStats { try script.next() }
    func totalBytes() throws -> UInt64 { memsize }
}

struct FakePressure: PressureReading {
    let script: Script<Int32>
    func level() throws -> Int32 { try script.next() }
}

struct FakeNet: NetCountersReading {
    let script: Script<[String: NetCounters]>
    func read() throws -> [String: NetCounters] { try script.next() }
}

struct FakeDisk: DiskReading {
    let script: Script<DiskUsage>
    func read() throws -> DiskUsage { try script.next() }
}

final class LogSpy: LedgeLogging, @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    func log(_ level: LogLevel, _ message: String) { lock.withLock { _lines.append(message) } }
    var lines: [String] { lock.withLock { _lines } }
}

/// One core, cumulative ticks: `busy` user ticks and `idle` idle ticks added per sample.
func cumulativeTicks(busyPerSample: [UInt32], total: UInt32 = 1000) -> [[CoreTicks]] {
    var user: UInt32 = 0, idle: UInt32 = 0
    var out = [[CoreTicks(user: 0, system: 0, idle: 0, nice: 0)]]
    for b in busyPerSample {
        user += b; idle += total - b
        out.append([CoreTicks(user: user, system: 0, idle: idle, nice: 0)])
    }
    return out
}

let vmSample = VMStats(active: 1000, wired: 500, compressed: 250, pageSize: 16384)
let diskSample: DiskUsage = (freeBytes: 50 * 1_073_741_824, totalBytes: 500 * 1_073_741_824)
let steadyNet: [String: NetCounters] = ["en0": NetCounters(rx: 1000, tx: 1000)]

struct Rig {
    let service: SystemStatsService
    let hub: Hub
    let clock: ManualClock
    let log: LogSpy
    let cpu: Script<[CoreTicks]>, vm: Script<VMStats>, pressure: Script<Int32>, net: Script<[String: NetCounters]>, disk: Script<DiskUsage>

    /// Drives one `sample()` after moving the clock forward one second.
    func step(_ seconds: Double = 1) async {
        clock.advance(by: .milliseconds(Int(seconds * 1000)))
        await service.sample()
    }

    func slice() async -> (env: AnySliceEnvelope, data: SystemSlice?)? {
        guard let env = await hub.snapshot()["system"] else { return nil }
        var decoded: SystemSlice?
        if let raw = env.data {
            decoded = try? JSONDecoder().decode(SystemSlice.self, from: JSONEncoder().encode(raw))
        }
        return (env, decoded)
    }
}

func makeRig(
    cpu: [Result<[CoreTicks], Error>] = cumulativeTicks(busyPerSample: [400]).map { .success($0) },
    vm: [Result<VMStats, Error>] = [.success(vmSample)],
    pressure: [Result<Int32, Error>] = [.success(1)],
    net: [Result<[String: NetCounters], Error>] = [.success(steadyNet)],
    disk: [Result<DiskUsage, Error>] = [.success(diskSample)],
    memsize: UInt64 = 17_179_869_184
) async throws -> Rig {
    let home = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("ss-\(UInt32.random(in: 0...0xFFFFFF))", isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let paths = Paths(appSupport: home, dotLedge: home.appendingPathComponent("dot"))
    let clock = ManualClock()
    let log = LogSpy()
    let hub = Hub(paths: paths, clock: clock)
    let cpuS = Script(cpu), vmS = Script(vm), prS = Script(pressure), netS = Script(net), diskS = Script(disk)
    let service = SystemStatsService(
        cpu: FakeCPU(script: cpuS), vm: FakeVM(script: vmS, memsize: memsize), pressure: FakePressure(script: prS),
        net: FakeNet(script: netS), disk: FakeDisk(script: diskS), clock: clock, logger: log)
    await service.attach(hub: hub)
    return Rig(service: service, hub: hub, clock: clock, log: log, cpu: cpuS, vm: vmS, pressure: prS, net: netS, disk: diskS)
}

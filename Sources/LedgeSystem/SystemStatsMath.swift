import Foundation
import LedgeProto

/// Pure functions of the system collector (no OS access).
enum SystemStatsMath {
    struct CPUUsage: Equatable {
        var total: Double
        var perCore: [Double]
    }

    /// Tick deltas between two reads (UInt32 wrap-safe). `total` is busy ticks over all ticks of all cores, not the mean of
    /// the per-core percentages. `nil` when the core count differs, or any core saw no ticks at all (nothing to compute).
    static func cpuUsage(prev: [CoreTicks], cur: [CoreTicks]) -> CPUUsage? {
        guard !cur.isEmpty, prev.count == cur.count else { return nil }
        var busySum = 0.0, totalSum = 0.0
        var perCore: [Double] = []
        for (p, c) in zip(prev, cur) {
            let busy = Double(c.user &- p.user) + Double(c.system &- p.system) + Double(c.nice &- p.nice)
            let total = busy + Double(c.idle &- p.idle)
            guard total > 0 else { return nil }
            perCore.append(busy * 100 / total)
            busySum += busy
            totalSum += total
        }
        return CPUUsage(total: busySum * 100 / totalSum, perCore: perCore)
    }

    static func memUsedBytes(_ s: VMStats) -> UInt64 { (s.active &+ s.wired &+ s.compressed) &* s.pageSize }

    /// 1 normal, 2 warn, 4 critical; anything else is unknown (`nil`).
    static func pressure(raw: Int32) -> PressureLevel? {
        switch raw {
        case 1: return .normal
        case 2: return .warn
        case 4: return .critical
        default: return nil
        }
    }

    /// Bytes per second over interfaces present in both reads. Interfaces that vanished or are new contribute nothing.
    static func netBps(prev: [String: NetCounters], cur: [String: NetCounters], elapsed: Double) -> (down: Double, up: Double)? {
        guard elapsed > 0 else { return nil }
        var down = 0.0, up = 0.0
        for (name, c) in cur {
            guard let p = prev[name] else { continue }
            down += Double(c.rx &- p.rx)
            up += Double(c.tx &- p.tx)
        }
        return (down / elapsed, up / elapsed)
    }

    /// The publish gate: a new slice goes out only when this changes (cpu 1 %, memory 10 MiB, net 1 KiB/s, disk 100 MiB).
    struct Bucket: Equatable {
        var cpu: Int, mem: Int, down: Int, up: Int, pressure: PressureLevel, disk: Int, cores: Int
    }

    static func bucket(_ s: SystemSlice) -> Bucket {
        func rounded(_ value: Double, step: Double) -> Int { Int((value / step).rounded()) }
        return Bucket(
            cpu: rounded(s.cpu.pct, step: 1),
            mem: rounded(Double(s.mem.usedBytes), step: 10 * 1_048_576),
            down: rounded(s.net.downBps, step: 1024),
            up: rounded(s.net.upBps, step: 1024),
            pressure: s.mem.pressure,
            disk: rounded(Double(s.disk.freeBytes), step: 100 * 1_048_576),
            cores: s.cores)
    }
}

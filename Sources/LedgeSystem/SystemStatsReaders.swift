import Darwin
import Foundation

// Every OS access of the system collector sits behind one of these protocols (plan: W2 test seam conventions).

struct CoreTicks: Equatable, Sendable {
    var user: UInt32, system: UInt32, idle: UInt32, nice: UInt32
}

/// Page counts, not bytes.
struct VMStats: Equatable, Sendable {
    var active: UInt64, wired: UInt64, compressed: UInt64, pageSize: UInt64
}

/// `ifi_ibytes` / `ifi_obytes` are 32-bit and wrap at 4 GiB.
struct NetCounters: Equatable, Sendable {
    var rx: UInt32, tx: UInt32
}

typealias DiskUsage = (freeBytes: UInt64, totalBytes: UInt64)

protocol CPUTicksReading: Sendable { func read() throws -> [CoreTicks] }
protocol VMStatsReading: Sendable {
    func read() throws -> VMStats
    func totalBytes() throws -> UInt64
}
protocol PressureReading: Sendable { func level() throws -> Int32 }
protocol NetCountersReading: Sendable { func read() throws -> [String: NetCounters] }
protocol DiskReading: Sendable { func read() throws -> DiskUsage }

struct StatsReadError: Error, CustomStringConvertible {
    let description: String
    init(_ what: String) { description = what }
}

/// Which interfaces count towards the network totals; the real reader applies it.
enum NetInterfaceFilter {
    private static let rejectedPrefixes = ["lo", "awdl", "llw", "utun", "bridge"]

    static func accepts(name: String, flags: UInt32) -> Bool {
        guard flags & UInt32(IFF_UP) != 0 else { return false }
        return !rejectedPrefixes.contains { name.hasPrefix($0) }
    }
}

// MARK: real readers

struct MachCPUTicksReader: CPUTicksReading {
    func read() throws -> [CoreTicks] {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard kr == KERN_SUCCESS, let info else { throw StatsReadError("host_processor_info \(kr)") }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let stride = Int(CPU_STATE_MAX)
        return (0..<Int(cpuCount)).map { i in
            func tick(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[i * stride + Int(state)]) }
            return CoreTicks(user: tick(CPU_STATE_USER), system: tick(CPU_STATE_SYSTEM),
                             idle: tick(CPU_STATE_IDLE), nice: tick(CPU_STATE_NICE))
        }
    }
}

struct MachVMStatsReader: VMStatsReading {
    func read() throws -> VMStats {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { throw StatsReadError("host_statistics64 \(kr)") }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else { throw StatsReadError("host_page_size") }
        return VMStats(active: UInt64(stats.active_count), wired: UInt64(stats.wire_count),
                       compressed: UInt64(stats.compressor_page_count), pageSize: UInt64(pageSize))
    }

    func totalBytes() throws -> UInt64 {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname("hw.memsize", &value, &size, nil, 0) == 0 else { throw StatsReadError("sysctl hw.memsize") }
        return value
    }
}

struct SysctlPressureReader: PressureReading {
    func level() throws -> Int32 {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &value, &size, nil, 0) == 0 else {
            throw StatsReadError("sysctl kern.memorystatus_vm_pressure_level")
        }
        return value
    }
}

struct GetifaddrsNetReader: NetCountersReading {
    func read() throws -> [String: NetCounters] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { throw StatsReadError("getifaddrs") }
        defer { freeifaddrs(head) }
        var out: [String: NetCounters] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            cursor = entry.pointee.ifa_next
            guard let addr = entry.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  let data = entry.pointee.ifa_data else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            guard NetInterfaceFilter.accepts(name: name, flags: entry.pointee.ifa_flags) else { continue }
            let counters = data.assumingMemoryBound(to: if_data.self).pointee
            out[name] = NetCounters(rx: counters.ifi_ibytes, tx: counters.ifi_obytes)
        }
        return out
    }
}

struct VolumeDiskReader: DiskReading {
    func read() throws -> DiskUsage {
        let values = try URL(fileURLWithPath: "/").resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        guard let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity else {
            throw StatsReadError("volume capacity")
        }
        return (freeBytes: UInt64(max(free, 0)), totalBytes: UInt64(max(total, 0)))
    }
}

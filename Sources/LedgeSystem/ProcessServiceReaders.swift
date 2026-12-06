import Darwin
import Foundation

/// Process table access; the real implementation wraps libproc.
public protocol ProcessTableReading: Sendable {
    /// Every pid whose task info can be read (root-owned processes are omitted from the CPU ranking).
    func list() throws -> [RawProc]
    func info(pid: Int32) -> RawProc?
    func owner(pid: Int32) -> UInt32?
    func cwd(pid: Int32) -> String?
}

public extension ProcessTableReading {
    func owner(pid: Int32) -> UInt32? { info(pid: pid)?.uid }
}

/// Signal delivery and identity of Ledge itself.
public protocol ProcessControlling: Sendable {
    func signal(_ sig: Int32, pid: Int32) throws
    var currentUID: UInt32 { get }
    var ownPID: Int32 { get }
}

struct PosixProcessControl: ProcessControlling {
    var currentUID: UInt32 { getuid() }
    var ownPID: Int32 { getpid() }
    func signal(_ sig: Int32, pid: Int32) throws {
        if kill(pid, sig) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

struct LibprocTable: ProcessTableReading {
    /// `pti_total_*` are mach absolute ticks; Apple Silicon is 125/3 ns per tick, not 1/1.
    private let timebase: (numer: UInt64, denom: UInt64) = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return (UInt64(max(tb.numer, 1)), UInt64(max(tb.denom, 1)))
    }()

    private func ticksToNs(_ ticks: UInt64) -> UInt64 {
        (ticks / timebase.denom) * timebase.numer + (ticks % timebase.denom) * timebase.numer / timebase.denom
    }

    func list() throws -> [RawProc] {
        let bytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard bytes > 0 else { throw POSIXError(.EPERM) }
        var pids = [pid_t](repeating: 0, count: Int(bytes) / MemoryLayout<pid_t>.size + 32)
        let got = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard got > 0 else { throw POSIXError(.EPERM) }
        return pids.prefix(Int(got) / MemoryLayout<pid_t>.size).compactMap { $0 > 0 ? info(pid: $0) : nil }
    }

    func info(pid: Int32) -> RawProc? {
        var task = proc_taskinfo()
        let taskSize = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, taskSize) == taskSize else { return nil }
        var bsd = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, bsdSize) == bsdSize else { return nil }
        let comm = withUnsafePointer(to: &bsd.pbi_comm) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
        }
        return RawProc(
            pid: pid, ppid: Int32(bsd.pbi_ppid), uid: bsd.pbi_uid, startedAt: Int(bsd.pbi_start_tvsec),
            comm: comm, path: path(pid: pid), cpuTimeNs: ticksToNs(task.pti_total_user &+ task.pti_total_system),
            rssBytes: task.pti_resident_size
        )
    }

    func cwd(pid: Int32) -> String? {
        var vnode = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnode, size) == size else { return nil }
        let path = withUnsafePointer(to: &vnode.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return path.isEmpty ? nil : path
    }

    func owner(pid: Int32) -> UInt32? {
        // macOS permits this short identity query even when task metrics are restricted.
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return info.pbsi_uid
    }

    private func path(pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        return String(cString: buf)
    }
}

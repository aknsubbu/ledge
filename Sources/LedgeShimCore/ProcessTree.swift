import Darwin

/// Read-only process-tree queries (libproc + sysctl). No TCC-gated API: shims run under the user's terminal.
public protocol ProcessTree {
    func parent(of pid: Int32) -> Int32?
    func executablePath(of pid: Int32) -> String?
    /// `argv[0]` as passed to exec (S1 Q6: the versioned binary's exe basename is `2.1.x`, argv[0] is `claude`).
    func argv0(of pid: Int32) -> String?
    /// `/dev/ttysNNN`, or nil without a controlling terminal.
    func controllingTTY(of pid: Int32) -> String?
}

public enum ClaudeProcessMatcher {
    /// argv[0] basename `claude`, else an executable path that is `claude` or under `/claude/versions/`.
    public static func matches(argv0: String?, path: String?) -> Bool {
        func base(_ s: String) -> Substring { s.split(separator: "/", omittingEmptySubsequences: true).last ?? "" }
        if let a = argv0, base(a) == "claude" { return true }
        if let p = path, p.contains("/claude/versions/") || base(p) == "claude" { return true }
        return false
    }
}

public enum ClaudeAncestry {
    public static let maxHops = 16

    /// Nearest ancestor (starting at `startingAt` itself) that looks like Claude Code.
    public static func findClaude(startingAt start: Int32, tree: ProcessTree) -> Int32? {
        var pid = start
        var seen = Set<Int32>()
        for _ in 0..<maxHops {
            if pid <= 1 || !seen.insert(pid).inserted { return nil }
            if ClaudeProcessMatcher.matches(argv0: tree.argv0(of: pid), path: tree.executablePath(of: pid)) { return pid }
            guard let next = tree.parent(of: pid) else { return nil }
            pid = next
        }
        return nil
    }

    /// Claude pid plus ITS controlling tty (the hook's own process has none, S1); falls back to the shim's own tty.
    public static func discover(parent: Int32, shimPid: Int32, tree: ProcessTree) -> (claudePid: Int32?, tty: String?) {
        let pid = findClaude(startingAt: parent, tree: tree)
        let tty = pid.flatMap { tree.controllingTTY(of: $0) } ?? tree.controllingTTY(of: shimPid)
        return (pid, tty)
    }
}

public struct SystemProcessTree: ProcessTree {
    public init() {}

    private func bsdInfo(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    public func parent(of pid: Int32) -> Int32? { bsdInfo(pid).map { Int32(bitPattern: $0.pbi_ppid) } }

    public func controllingTTY(of pid: Int32) -> String? {
        guard let info = bsdInfo(pid), info.e_tdev != UInt32.max else { return nil }
        var buf = [CChar](repeating: 0, count: 64)
        guard devname_r(dev_t(info.e_tdev), S_IFCHR, &buf, Int32(buf.count)) != nil else { return nil }
        let name = String(cString: buf)
        return name.isEmpty ? nil : "/dev/" + name
    }

    public func executablePath(of pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : nil
    }

    /// `sysctl(KERN_PROCARGS2)`: [argc: Int32][exec path NUL][NUL padding][argv0 NUL]…
    public func argv0(of pid: Int32) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 8 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 8 else { return nil }
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }          // exec path
        while i < size, buf[i] == 0 { i += 1 }          // padding
        let start = i
        while i < size, buf[i] != 0 { i += 1 }
        guard i > start else { return nil }
        return String(decoding: buf[start..<i], as: UTF8.self)
    }
}

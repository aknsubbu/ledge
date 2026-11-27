import Foundation

/// One row of the process table as read from the OS (before ranking).
public struct RawProc: Sendable, Equatable {
    public var pid: Int32
    public var ppid: Int32
    public var uid: UInt32
    public var startedAt: Int        // unix seconds
    public var comm: String
    public var path: String?
    public var cpuTimeNs: UInt64     // cumulative user + system CPU time
    public var rssBytes: UInt64

    public init(pid: Int32, ppid: Int32, uid: UInt32, startedAt: Int, comm: String, path: String?, cpuTimeNs: UInt64, rssBytes: UInt64) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.startedAt = startedAt
        self.comm = comm
        self.path = path
        self.cpuTimeNs = cpuTimeNs
        self.rssBytes = rssBytes
    }
}

/// Pure naming and safety rules for the process list.
enum ProcessRules {
    private static let interpreters: Set<String> = ["node", "python", "python3", "ruby", "go", "bun", "deno", "java"]
    private static let protectedNames: Set<String> = ["kernel_task", "WindowServer", "loginwindow", "launchd"]

    private static func basename(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }

    private static func executableName(path: String?, comm: String) -> String {
        guard let path, !path.isEmpty else { return comm }
        return basename(path)
    }

    /// Outermost `.app` component without its suffix, else the executable basename.
    static func group(path: String?, comm: String) -> String {
        if let path, let app = path.split(separator: "/").first(where: { $0.hasSuffix(".app") }) {
            return String(app.dropLast(4))
        }
        return executableName(path: path, comm: comm)
    }

    static func displayName(path: String?, comm: String, cwd: String?) -> String {
        let exe = executableName(path: path, comm: comm)
        guard let cwd, !cwd.isEmpty else { return exe }
        let isInterpreter = interpreters.contains(exe) || exe.range(of: "^python[0-9.]+$", options: .regularExpression) != nil
        guard isInterpreter else { return exe }
        let dir = basename(cwd)
        return dir.isEmpty || dir == "/" ? exe : "\(exe) · \(dir)"
    }

    /// Stricter than root-only by design: any process owned by another uid is not killable (Resolution #10).
    static func isKillable(_ p: RawProc, ownUID: UInt32, ownPID: Int32) -> Bool {
        if p.uid != ownUID || p.pid <= 1 || p.pid == ownPID { return false }
        return !protectedNames.contains(p.comm) && !protectedNames.contains(executableName(path: p.path, comm: p.comm))
    }
}

import Darwin

/// Environment lookup seam (tests pass a dictionary; the executables use the process environment).
public struct ShimEnv {
    private let lookup: (String) -> String?
    public init(_ dict: [String: String]) { lookup = { dict[$0] } }
    private init(lookup: @escaping (String) -> String?) { self.lookup = lookup }
    public static let process = ShimEnv(lookup: { getenv($0).map { String(cString: $0) } })
    public subscript(_ key: String) -> String? { lookup(key) }
}

/// Mirrors `LedgeCore.Paths` (shims depend on LedgeProto only): `LEDGE_HOME` set => `appSupport = $LEDGE_HOME`,
/// `dotLedge = $LEDGE_HOME/dot`; unset => `~/Library/Application Support/Ledge` and `~/.ledge`.
public enum ShimPaths {
    static func home(_ env: ShimEnv) -> String {
        if let h = env["HOME"], !h.isEmpty { return h }
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return String(cString: dir) }
        return "/"
    }
    public static func ingestSocket(env: ShimEnv) -> String {
        if let l = env["LEDGE_HOME"], !l.isEmpty { return l + "/run/ingest.sock" }
        return home(env) + "/Library/Application Support/Ledge/run/ingest.sock"
    }
    public static func originalStatusline(env: ShimEnv) -> String {
        if let l = env["LEDGE_HOME"], !l.isEmpty { return l + "/dot/original-statusline.json" }
        return home(env) + "/.ledge/original-statusline.json"
    }
}

public enum StdinReader {
    public enum Status: Equatable { case eof, oversize, timeout, tty, error }

    /// Reads fd 0 to EOF under `deadline`. Bytes past `retainLimit` are drained but not kept (`.oversize`), so the
    /// writer never blocks on a full pipe. A terminal stdin is never read (a hook run by hand must not hang).
    public static func read(fd: Int32 = 0, retainLimit: Int, deadline: Deadline) -> (bytes: [UInt8], status: Status) {
        if isatty(fd) != 0 { return ([], .tty) }
        var bytes = [UInt8]()
        var oversize = false
        var tmp = [UInt8](repeating: 0, count: 65536)
        while true {
            switch waitFor(fd: fd, events: Int16(POLLIN), deadline: deadline) {
            case .timeout: return (bytes, .timeout)
            case .failed: return (bytes, .error)
            case .ready(let revents):
                if revents & Int16(POLLNVAL) != 0 { return (bytes, .error) }
                let n = Darwin.read(fd, &tmp, tmp.count)
                if n > 0 {
                    if oversize || bytes.count + n > retainLimit { oversize = true; bytes = [] } else { bytes.append(contentsOf: tmp[0..<n]) }
                } else if n == 0 {
                    return (bytes, oversize ? .oversize : .eof)
                } else if errno != EINTR && errno != EAGAIN {
                    return (bytes, .error)
                }
            }
        }
    }
}

/// Uses only write(2) and errno so the termination handler can use it too.
func writeAll(fd: Int32, bytes: UnsafeRawPointer, count: Int) -> Bool {
    var offset = 0
    while offset < count {
        let written = write(fd, bytes.advanced(by: offset), count - offset)
        if written > 0 { offset += written }
        else if written < 0 && errno == EINTR { continue }
        else { return false }
    }
    return true
}

/// Joinable POSIX thread (Darwin only).
final class ShimThread {
    private final class Box { let work: () -> Void; init(_ w: @escaping () -> Void) { work = w } }
    private var tid: pthread_t?

    init?(_ work: @escaping () -> Void) {
        let box = Unmanaged.passRetained(Box(work))
        var t: pthread_t?
        let rc = pthread_create(&t, nil, { arg in
            Unmanaged<Box>.fromOpaque(arg).takeRetainedValue().work()
            return nil
        }, box.toOpaque())
        if rc != 0 { box.release(); return nil }
        tid = t
    }

    func join() {
        if let t = tid { pthread_join(t, nil); tid = nil }
    }
}

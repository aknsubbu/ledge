import Foundation

/// One listening TCP socket as `lsof` reports it.
struct Listener: Equatable, Sendable {
    var pid: Int32
    var command: String
    var port: Int
}

/// Who owns a listening pid, from libproc.
struct ListenerOwner: Equatable, Sendable {
    var uid: UInt32
    /// `nil` when `proc_pidpath` is refused.
    var exePath: String?
    /// Unix seconds.
    var startedAt: Int
}

enum LsofParser {
    /// Parses `lsof -Fpcn` output: `p<pid>` starts a process, `c<command>` names it, each `n<addr>:<port>` is a
    /// listening address. Dual-stack sockets repeat the port, so (pid, port) pairs collapse. Anything that does
    /// not parse (a `p` that is not a number, a port outside 1…65535, lines before the first pid) is ignored.
    static func parse(_ text: String) -> [Listener] {
        var out: [Listener] = []
        var seen = Set<[Int]>()
        var pid: Int32?
        var command = ""
        for line in text.split(whereSeparator: \.isNewline) {
            guard let tag = line.first else { continue }
            let value = line.dropFirst()
            switch tag {
            case "p":
                pid = Int32(value)
                command = ""
            case "c":
                command = String(value)
            case "n":
                guard let pid, let colon = value.lastIndex(of: ":"), let port = Int(value[value.index(after: colon)...]),
                      (1...65535).contains(port), seen.insert([Int(pid), port]).inserted else { continue }
                out.append(Listener(pid: pid, command: command, port: port))
            default:
                continue
            }
        }
        return out
    }
}

enum ServerFilter {
    private static let denyList: Set<String> = [
        "ControlCenter", "rapportd", "identityservicesd", "sharingd", "WiFiAgent", "AirPlayXPCHelper", "ScreenSharingAgent",
        "screensharingd", "remoted", "netbiosd", "mDNSResponder", "SystemUIServer", "universalaccessd", "apsd",
    ]
    private static let systemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/"]
    private static let appFrameworks = try! NSRegularExpression(pattern: "^/Applications/[^/]+\\.app/Contents/Frameworks/")

    /// OS-owned listeners (ControlCenter on :5000/:7000, rapportd, ...) and app helper processes. The deny list is
    /// matched against both the executable basename and lsof's command name so it still works when the path
    /// cannot be resolved. Ledge's own pid is excluded by the service, which knows it.
    static func isSystemListener(exePath: String?, command: String) -> Bool {
        if denyList.contains(command) { return true }
        guard let exePath else { return false }
        if denyList.contains((exePath as NSString).lastPathComponent) { return true }
        if systemPrefixes.contains(where: exePath.hasPrefix) { return true }
        return appFrameworks.firstMatch(in: exePath, range: NSRange(exePath.startIndex..., in: exePath)) != nil
    }
}

/// `~` and `~/…` only (not `~user`).
func expandTilde(_ path: String, home: String = NSHomeDirectory()) -> String {
    if path == "~" { return home }
    if path.hasPrefix("~/") { return home + path.dropFirst() }
    return path
}

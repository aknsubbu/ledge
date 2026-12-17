import Foundation
import LedgeCore
import LedgeProto

// Owner decision (2026-12-08): plan usage is refreshed every 30 s by running `claude -p "/usage"` so the numbers
// stay current even when the Claude sessions in use do not report to Ledge. Claude Code does its own sign-in; Ledge
// never reads the Keychain or calls the network for this. The probe runs with no MCP servers, no user settings and
// no session file, which keeps it to about 0.7 s and almost no CPU (an unrestricted run takes 9 s and ~24 CPU-s).

public enum UsageProbeError: Error, Equatable {
    case claudeNotFound
    case failed(Int32)
    case timedOut
}

public protocol UsageProbing: Sendable {
    /// Runs `/usage` and returns what it printed.
    func run() async throws -> String
}

enum UsageTextParser {
    /// Reads the two headline lines of `/usage`:
    ///   `Current session: 16% used · 28m of 5h · resets Dec 9 at 2pm (America/New_York)`
    ///   `Current week (all models): 59% used · day 7 of 7 · resets Dec 10 at 6am (America/New_York)`
    /// A window without a readable reset time is omitted (never shown as 0 %). Returns nil if neither line is found.
    static func parse(_ text: String, now: Date) -> (five: UsageWindow?, seven: UsageWindow?)? {
        var five: UsageWindow?, seven: UsageWindow?, found = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            let isFive = line.hasPrefix("Current session:"), isSeven = line.hasPrefix("Current week (all models):")
            guard isFive || isSeven else { continue }
            found = true
            guard let w = window(line, now: now) else { continue }
            if isFive { five = w } else { seven = w }
        }
        return found ? (five, seven) : nil
    }

    private static let pctRe = try! NSRegularExpression(pattern: #":\s*(\d+(?:\.\d+)?)%\s+used"#)
    private static let resetRe = try! NSRegularExpression(
        pattern: #"resets\s+(?:([A-Za-z]{3,9})\s+(\d{1,2})\s+at\s+)?(\d{1,2})(?::(\d{2}))?\s*([ap]m)\s*\(([^)]+)\)"#, options: [.caseInsensitive])
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    private static func group(_ m: NSTextCheckingResult, _ i: Int, in s: String) -> String? {
        let r = m.range(at: i)
        return r.location == NSNotFound ? nil : (s as NSString).substring(with: r)
    }

    private static func window(_ line: String, now: Date) -> UsageWindow? {
        let all = NSRange(line.startIndex..., in: line)
        guard let pm = pctRe.firstMatch(in: line, range: all), let pctText = group(pm, 1, in: line), let pct = Double(pctText),
              pct >= 0, pct <= 100, let rm = resetRe.firstMatch(in: line, range: all),
              let hourText = group(rm, 3, in: line), var hour = Int(hourText), (1...12).contains(hour),
              let ampm = group(rm, 5, in: line)?.lowercased(), let tzName = group(rm, 6, in: line),
              let tz = TimeZone(identifier: tzName) else { return nil }
        let minute = group(rm, 4, in: line).flatMap { Int($0) } ?? 0
        guard (0...59).contains(minute) else { return nil }
        hour = hour % 12 + (ampm == "pm" ? 12 : 0)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        var c = cal.dateComponents([.year, .month, .day], from: now)
        c.hour = hour; c.minute = minute; c.second = 0
        if let mon = group(rm, 1, in: line), let day = group(rm, 2, in: line).flatMap({ Int($0) }) {
            guard let mi = months.firstIndex(of: String(mon.lowercased().prefix(3))) else { return nil }
            c.month = mi + 1; c.day = day
            guard var d = cal.date(from: c) else { return nil }
            if d < now.addingTimeInterval(-12 * 3600), let next = cal.date(byAdding: .year, value: 1, to: d) { d = next }   // Dec -> Jan rollover
            return UsageWindow(usedPct: pct, resetsAt: Int(d.timeIntervalSince1970))
        }
        guard var d = cal.date(from: c) else { return nil }                    // no date: the next time it is that hour
        if d <= now, let next = cal.date(byAdding: .day, value: 1, to: d) { d = next }
        return UsageWindow(usedPct: pct, resetsAt: Int(d.timeIntervalSince1970))
    }
}

/// Runs the probe. `poll()` is called on the usage service's 30 s tick; failures back off so a broken `claude`
/// is not respawned every 30 s.
public actor UsagePoller {
    public struct Reading: Equatable, Sendable {
        public var five: UsageWindow?, seven: UsageWindow?
        public var asOf: Int
    }

    private let probe: UsageProbing
    private let clock: LedgeClock
    private let logger: LedgeLogging
    private let interval: Int

    private var nextDue: Date?
    private var lastSuccess: Date?
    private var errorStreak = 0
    private var lastNote = ""

    public init(probe: UsageProbing, clock: LedgeClock = SystemClock(), logger: LedgeLogging = NullLogger(),
                interval: Duration = .seconds(30)) {
        self.probe = probe; self.clock = clock; self.logger = logger
        self.interval = Int(interval.components.seconds)
    }

    /// True while a probe succeeded within three intervals: statusline numbers (which can be a stale cache re-stamped
    /// by `refreshInterval`) must not overwrite them.
    public var isFresh: Bool {
        guard let t = lastSuccess else { return false }
        return clock.now().timeIntervalSince(t) < Double(interval * 3)
    }

    public func poll() async -> Reading? {
        let now = clock.now()
        if let due = nextDue, now < due { return nil }
        nextDue = nil
        let text: String
        do { text = try await probe.run() } catch UsageProbeError.claudeNotFound {
            return failed("the claude command was not found (set LEDGE_CLAUDE_BIN)", backoff: 300)
        } catch UsageProbeError.timedOut {
            return failed("claude /usage timed out", backoff: nextErrorBackoff())
        } catch UsageProbeError.failed(let code) {
            return failed("claude /usage exited with status \(code) (signed out?)", backoff: nextErrorBackoff())
        } catch {
            return failed("claude /usage could not run", backoff: nextErrorBackoff())
        }
        guard let r = UsageTextParser.parse(text, now: now) else {
            return failed("claude /usage printed something unexpected", backoff: nextErrorBackoff())
        }
        errorStreak = 0; lastSuccess = now; lastNote = ""
        return Reading(five: r.five, seven: r.seven, asOf: Int(now.timeIntervalSince1970))
    }

    private func nextErrorBackoff() -> Int {
        errorStreak += 1
        return min(300, interval * (1 << min(errorStreak - 1, 4)))
    }

    private func failed(_ what: String, backoff: Int) -> Reading? {
        nextDue = clock.now().addingTimeInterval(TimeInterval(backoff))
        if what != lastNote { lastNote = what; logger.log(.warn, "usage poll: \(what); next try in \(backoff)s") }
        return nil
    }
}

// MARK: live implementation

private final class TimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

public struct ClaudeUsageProbe: UsageProbing {
    public var executable: String?
    public var claudeConfigDir: String?      // nil = inherit; "default" = remove CLAUDE_CONFIG_DIR (use the normal login)
    public var workDir: URL
    public var timeout: TimeInterval

    public init(executable: String? = nil, claudeConfigDir: String? = nil,
                // Under ~/.ledge, not the temp folder, which sandboxed agents can usually write.
                workDir: URL = Paths.fromEnvironment().dotLedge.appendingPathComponent("usage-probe", isDirectory: true),
                timeout: TimeInterval = 20) {
        self.executable = executable; self.claudeConfigDir = claudeConfigDir; self.workDir = workDir; self.timeout = timeout
    }

    /// A GUI app has a minimal PATH, so look where Claude Code installs itself.
    static func locate(home: String = NSHomeDirectory(), path: String = ProcessInfo.processInfo.environment["PATH"] ?? "") -> String? {
        let fixed = ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude"]
        let onPath = path.split(separator: ":").map { "\($0)/claude" }
        return (fixed + onPath).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public func run() async throws -> String {
        guard let exe = executable ?? Self.locate() else { throw UsageProbeError.claudeNotFound }
        let dir = workDir, limit = timeout, configDir = claudeConfigDir
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                do {
                    let fm = FileManager.default
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
                    // `project` settings come from here; nothing but a stranger would have put any.
                    try? fm.removeItem(at: dir.appendingPathComponent(".claude"))
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: exe)
                    // No MCP servers, no user/plugin settings, no session file: keeps it fast and side-effect free.
                    p.arguments = ["-p", "/usage", "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#,
                                   "--setting-sources", "project", "--no-session-persistence",
                                   "--settings", #"{"disableAllHooks":true}"#]
                    p.currentDirectoryURL = dir
                    var env = ProcessInfo.processInfo.environment
                    if let configDir { if configDir == "default" { env["CLAUDE_CONFIG_DIR"] = nil } else { env["CLAUDE_CONFIG_DIR"] = configDir } }
                    p.environment = env
                    let out = Pipe()
                    p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
                    try p.run()
                    let flag = TimeoutFlag()
                    let killer = DispatchWorkItem { flag.set(); if p.isRunning { p.terminate() } }
                    DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: killer)
                    let data = out.fileHandleForReading.readDataToEndOfFile()
                    p.waitUntilExit(); killer.cancel()
                    if flag.isSet { cont.resume(throwing: UsageProbeError.timedOut) }
                    else if p.terminationStatus != 0 { cont.resume(throwing: UsageProbeError.failed(p.terminationStatus)) }
                    else { cont.resume(returning: String(decoding: data, as: UTF8.self)) }
                } catch { cont.resume(throwing: error) }
            }
        }
    }
}

extension UsagePoller {
    /// The poller the app uses. Environment: `LEDGE_USAGE_POLL=0` turns it off (test harnesses); `LEDGE_CLAUDE_BIN`
    /// names the claude executable; `LEDGE_USAGE_CLAUDE_HOME` sets the probe's `CLAUDE_CONFIG_DIR` (`default` removes it,
    /// for an instance that runs with a throwaway Claude config but should read the owner's real usage).
    static func live(logger: LedgeLogging, environment: [String: String] = ProcessInfo.processInfo.environment) -> UsagePoller? {
        if environment["LEDGE_USAGE_POLL"] == "0" { return nil }
        let probe = ClaudeUsageProbe(executable: environment["LEDGE_CLAUDE_BIN"], claudeConfigDir: environment["LEDGE_USAGE_CLAUDE_HOME"])
        return UsagePoller(probe: probe, logger: logger)
    }
}

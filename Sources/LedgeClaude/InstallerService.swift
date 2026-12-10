import Foundation
import LedgeCore
import LedgeProto

/// Installs and removes Ledge's hooks and statusLine wrapper in Claude's `settings.json`.
/// Every write is preceded by a diff preview and a byte-identical backup; `uninstall` removes only our entries.
public final class InstallerService: LedgeService, @unchecked Sendable {
    public let name = "installer"

    private let target: Result<URL, LedgeError>
    private let savedStatuslinePath: URL
    private let shim: ShimPaths
    private let deployer: ShimDeployer?
    private let clock: LedgeClock
    private let logger: LedgeLogging
    private let approvalTimeoutOverride: Int?

    private let lock = NSLock()
    private var hub: Hub?
    private var pending: Pending?

    private struct Stamp: Equatable {
        var exists: Bool
        var sha: String
        var mtimeNs: Int64
        var mode: mode_t
    }
    private struct Pending {
        var stamp: Stamp
        var resolved: URL
        var planned: PlannedInstall
        var savedStatusLine: JSONValue?     // the user's non-ours statusLine object to preserve
        var clearSaved: Bool                // statusLine absent: any older saved file is stale
    }

    public init(settingsPath: URL, savedStatuslinePath: URL, shim: ShimPaths, deployer: ShimDeployer?, clock: LedgeClock = SystemClock(),
                logger: LedgeLogging = NullLogger(), approvalTimeoutSec: Int? = nil) {
        self.target = .success(settingsPath)
        self.savedStatuslinePath = savedStatuslinePath
        self.shim = shim
        self.deployer = deployer
        self.clock = clock
        self.logger = logger
        self.approvalTimeoutOverride = approvalTimeoutSec
    }

    /// Real wiring: `CLAUDE_CONFIG_DIR ?? ~/.claude`; refuses when `LEDGE_HOME` is set without `CLAUDE_CONFIG_DIR`.
    public init() {
        let paths = Paths.fromEnvironment()
        let logger = StderrLogger()
        self.target = Result { try Self.defaultSettingsPath() }.mapError { $0 as? LedgeError ?? LedgeError(code: .internal, message: "\($0)") }
        self.savedStatuslinePath = paths.originalStatusline
        let isDefault = paths == Paths.default()
        self.shim = ShimPaths(
            hook: isDefault ? "~/.ledge/bin/ledge-hook" : paths.binDir.appendingPathComponent("ledge-hook").path,
            statusline: isDefault ? "~/.ledge/bin/ledge-statusline" : paths.binDir.appendingPathComponent("ledge-statusline").path
        )
        self.deployer = ShimDeployer(paths: paths, logger: logger)
        self.clock = SystemClock()
        self.logger = logger
        self.approvalTimeoutOverride = nil
    }

    public static func defaultSettingsPath(env: [String: String] = ProcessInfo.processInfo.environment,
                                           home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        if let dir = env["CLAUDE_CONFIG_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("settings.json")
        }
        if let ledgeHome = env["LEDGE_HOME"], !ledgeHome.isEmpty {
            throw LedgeError(code: .unavailable, message: "Refusing to touch ~/.claude while LEDGE_HOME is set")
        }
        return home.appendingPathComponent(".claude", isDirectory: true).appendingPathComponent("settings.json")
    }

    public func start(hub: Hub) async {
        lock.withLock { self.hub = hub }
        do { try await deployer?.deploy() }
        catch { logger.log(.warn, "shim deploy failed: \((error as? LedgeError)?.message ?? "error")") }
    }

    public func stop() async {}

    public func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "claude.install.preview":
            return try JSONEncoder().encode(try await preview())
        case "claude.install.apply":
            return try JSONEncoder().encode(ClaudeInstallApplyResult(backupPath: try apply()))
        case "claude.install.uninstall":
            try uninstall()
            return Data("{}".utf8)
        default:
            return nil
        }
    }

    // MARK: preview

    func preview() async throws -> InstallPlan {
        let settingsPath = try target.get()
        let timeout: Int
        if let o = approvalTimeoutOverride { timeout = o }
        else if let hub = lock.withLock({ self.hub }) { timeout = await hub.settings().approvalTimeoutSec }
        else { timeout = InstallConfig().approvalTimeoutSec }

        let resolved = settingsPath.resolvingSymlinksInPath()
        let (value, stamp) = try readSettings(resolved)
        var planned: PlannedInstall
        do { planned = try InstallPlanner.planned(settings: value, shim: shim, cfg: InstallConfig(approvalTimeoutSec: timeout)) }
        catch { throw Self.badRequest(error) }
        planned.plan.settingsPath = settingsPath.path

        var saved: JSONValue?
        var clearSaved = false
        if let sl = value["statusLine"] {
            if sl["type"]?.stringValue == "command", !(sl["command"]?.stringValue.map { InstallPlanner.matchesShim($0, path: shim.statusline) } ?? false) {
                saved = sl
            }
        } else {
            clearSaved = true
        }
        lock.withLock { pending = Pending(stamp: stamp, resolved: resolved, planned: planned, savedStatusLine: saved, clearSaved: clearSaved) }
        return planned.plan
    }

    // MARK: apply

    func apply() throws -> String {
        _ = try target.get()
        guard let p = lock.withLock({ () -> Pending? in let v = pending; pending = nil; return v }) else {
            throw LedgeError(code: .invalidState, message: "Preview the install first")
        }
        let (_, current) = try readSettings(p.resolved)
        guard current == p.stamp else {
            throw LedgeError(code: .invalidState, message: "settings changed since preview")
        }
        guard !p.planned.plan.alreadyInstalled else { return "" }

        let backup = try makeBackup(of: p.resolved, stamp: current)
        if let saved = p.savedStatusLine {
            try atomicWrite(Data((InstallPlanner.canonicalText(saved) + "\n").utf8), to: savedStatuslinePath, mode: 0o600, expected: nil)
        } else if p.clearSaved {
            try? FileManager.default.removeItem(at: savedStatuslinePath)
        }
        let text = InstallPlanner.canonicalText(p.planned.newSettings) + "\n"
        try atomicWrite(Data(text.utf8), to: p.resolved, mode: current.exists ? current.mode : 0o600, expected: current)
        logger.log(.info, "claude hooks installed (\(p.planned.plan.changes.count) changes)")
        return backup?.path ?? ""
    }

    // MARK: uninstall

    public func uninstall() throws {
        let settingsPath = try target.get()
        let resolved = settingsPath.resolvingSymlinksInPath()
        let (value, stamp) = try readSettings(resolved)
        guard stamp.exists else { return }
        let saved = (try? Data(contentsOf: savedStatuslinePath)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
        let savedStatusLine = saved?.objectValue == nil ? nil : saved
        let result: InstallPlanner.Uninstalled
        do { result = try InstallPlanner.uninstalled(settings: value, shim: shim, savedStatusLine: savedStatusLine) }
        catch { throw Self.badRequest(error) }
        guard result.changed else { return }

        _ = try makeBackup(of: resolved, stamp: stamp)
        let text = InstallPlanner.canonicalText(result.settings) + "\n"
        try atomicWrite(Data(text.utf8), to: resolved, mode: stamp.mode, expected: stamp)
        try? FileManager.default.removeItem(at: savedStatuslinePath)
        logger.log(.info, "claude hooks uninstalled")
    }

    // MARK: file helpers

    private static func badRequest(_ error: Error) -> LedgeError {
        if let e = error as? LedgeError { return e }
        return LedgeError(code: .badRequest, message: "Settings file has an unexpected shape; Ledge will not modify it")
    }

    /// Missing or zero-byte file reads as `{}`. Anything that is not strict JSON object text is refused.
    private func readSettings(_ url: URL) throws -> (JSONValue, Stamp) {
        var st = stat()
        guard stat(url.path, &st) == 0 else {
            if errno == ENOENT { return (.object([:]), Stamp(exists: false, sha: sha256Hex(Data()), mtimeNs: 0, mode: 0o600)) }
            throw LedgeError(code: .internal, message: "Cannot read the settings file")
        }
        guard let data = FileManager.default.contents(atPath: url.path) else {
            throw LedgeError(code: .internal, message: "Cannot read the settings file")
        }
        let stamp = Stamp(exists: true, sha: sha256Hex(data),
                          mtimeNs: Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec),
                          mode: st.st_mode & 0o7777)
        if data.isEmpty { return (.object([:]), stamp) }
        let notStrict = LedgeError(code: .badRequest, message: "Settings file is not strict JSON (comments, trailing commas and a BOM are not supported); Ledge will not modify it")
        if data.starts(with: [0xEF, 0xBB, 0xBF]) || Self.hasTrailingComma(data) { throw notStrict }
        guard let obj = try? JSONSerialization.jsonObject(with: data), obj is [String: Any],
              let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { throw notStrict }
        return (value, stamp)
    }

    /// Foundation's parser accepts `[1,]` and `{"a":1,}`; strict JSON does not. Scans outside string literals.
    static func hasTrailingComma(_ data: Data) -> Bool {
        var inString = false, escaped = false, pendingComma = false
        for b in data {
            if inString {
                if escaped { escaped = false } else if b == 0x5C { escaped = true } else if b == 0x22 { inString = false }
                continue
            }
            switch b {
            case 0x20, 0x09, 0x0A, 0x0D: continue
            case 0x7D, 0x5D: if pendingComma { return true }
            default: break
            }
            pendingComma = b == 0x2C
            if b == 0x22 { inString = true }
        }
        return false
    }

    /// `<settings>.ledge-backup-<unix ms>` with mode 0600; nil when there was no file.
    private func makeBackup(of url: URL, stamp: Stamp) throws -> URL? {
        guard stamp.exists, let data = FileManager.default.contents(atPath: url.path) else { return nil }
        var ms = Int(clock.now().timeIntervalSince1970 * 1000)
        while true {
            let backup = URL(fileURLWithPath: url.path + ".ledge-backup-\(ms)")
            let fd = open(backup.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            if fd < 0 {
                if errno == EEXIST { ms += 1; continue }
                throw LedgeError(code: .internal, message: "Could not create a backup of the settings file")
            }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            do { try handle.write(contentsOf: data); try handle.close() }
            catch { try? FileManager.default.removeItem(at: backup); throw LedgeError(code: .internal, message: "Could not write the backup") }
            return backup
        }
    }

    /// Temp file in the same directory, re-check the original is unchanged (when `expected` is given), then `rename`.
    private func atomicWrite(_ data: Data, to url: URL, mode: mode_t, expected: Stamp?) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).ledge-tmp-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        // Created owner-only from the start (settings can hold secrets); widened to the final mode only after the data is written.
        guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]), chmod(tmp.path, mode) == 0 else {
            throw LedgeError(code: .internal, message: "Could not write a temporary file next to \(url.lastPathComponent)")
        }
        if let expected {
            let (_, now) = try readSettings(url)
            guard now == expected else { throw LedgeError(code: .invalidState, message: "settings changed since preview") }
        }
        guard rename(tmp.path, url.path) == 0 else {
            throw LedgeError(code: .internal, message: "Could not replace \(url.lastPathComponent)")
        }
    }
}

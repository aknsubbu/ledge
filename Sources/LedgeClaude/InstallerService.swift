import Foundation
import LedgeCore
import LedgeProto

/// Installs and removes Ledge's hooks (and Claude's statusLine wrapper) across supported agents.
/// Every write is preceded by a per-agent diff preview and a byte-identical backup; `uninstall` removes only our entries.
public final class InstallerService: LedgeService, @unchecked Sendable {
    public let name = "installer"

    private let claudeTarget: Result<URL, LedgeError>
    private let agentHome: URL?
    private let agentEnv: [String: String]
    private let savedStatuslinePath: URL
    private let shim: ShimPaths
    private let agentHookPath: String
    private let deployer: ShimDeployer?
    private let clock: LedgeClock
    private let logger: LedgeLogging
    private let approvalTimeoutOverride: Int?

    private let lock = NSLock()
    private var hub: Hub?
    private var pending: [AgentKind: Pending] = [:]
    private var connections: [AgentKind: Connection] = [:]

    // Only for the read-only indicator. Apply always rechecks the full file stamp.
    private struct Connection {
        var inode: ino_t
        var changeTime: timespec
        var timeout: Int
        var installed: Bool
    }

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
                logger: LedgeLogging = NullLogger(), approvalTimeoutSec: Int? = nil,
                agentHome: URL? = nil, agentEnv: [String: String] = [:]) {
        self.claudeTarget = .success(settingsPath)
        self.agentHome = agentHome
        self.agentEnv = agentEnv
        self.savedStatuslinePath = savedStatuslinePath
        self.shim = shim
        if shim.hook.hasPrefix("~/"), let agentHome {
            self.agentHookPath = agentHome.appendingPathComponent(String(shim.hook.dropFirst(2))).path
        } else {
            self.agentHookPath = shim.hook
        }
        self.deployer = deployer
        self.clock = clock
        self.logger = logger
        self.approvalTimeoutOverride = approvalTimeoutSec
    }

    /// Real wiring: `CLAUDE_CONFIG_DIR ?? ~/.claude`; refuses when `LEDGE_HOME` is set without `CLAUDE_CONFIG_DIR`.
    public init() {
        let paths = Paths.fromEnvironment()
        let logger = StderrLogger()
        let env = ProcessInfo.processInfo.environment
        self.claudeTarget = Result { try Self.defaultSettingsPath(env: env) }.mapError { $0 as? LedgeError ?? LedgeError(code: .internal, message: "\($0)") }
        self.agentHome = FileManager.default.homeDirectoryForCurrentUser
        self.agentEnv = env
        self.savedStatuslinePath = paths.originalStatusline
        let isDefault = paths == Paths.default()
        self.shim = ShimPaths(
            hook: isDefault ? "~/.ledge/bin/ledge-hook" : paths.binDir.appendingPathComponent("ledge-hook").path,
            statusline: isDefault ? "~/.ledge/bin/ledge-statusline" : paths.binDir.appendingPathComponent("ledge-statusline").path
        )
        self.agentHookPath = paths.binDir.appendingPathComponent("ledge-hook").path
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
            let agent = try Self.parseAgent(params)
            return try JSONEncoder().encode(try await preview(agent: agent))
        case "claude.install.apply":
            let request = try Self.decodeParams(ClaudeInstallApplyParams.self, params)
            let backup = try await apply(agent: request.agent ?? .claude, previewId: request.previewId)
            return try JSONEncoder().encode(ClaudeInstallApplyResult(backupPath: backup))
        case "claude.install.uninstall":
            let agent = try Self.parseAgent(params)
            try uninstall(agent: agent)
            return Data("{}".utf8)
        default:
            return nil
        }
    }

    private static func parseAgent(_ params: Data) throws -> AgentKind {
        try decodeParams(ClaudeInstallParams.self, params).agent ?? .claude
    }

    private static func decodeParams<T: Decodable>(_ type: T.Type, _ params: Data) throws -> T {
        let data = params.isEmpty ? Data("{}".utf8) : params
        guard let decoded = try? JSONDecoder().decode(type, from: data) else {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
        return decoded
    }

    private func targetPath(for agent: AgentKind) throws -> URL {
        if agent == .claude { return try claudeTarget.get() }
        guard let agentHome else {
            throw LedgeError(code: .unavailable, message: "No agent home configured")
        }
        return try AgentHookPlanner.configPath(agent, home: agentHome, env: agentEnv)
    }

    // MARK: Connection status and preview

    private func approvalTimeout() async -> Int {
        if let approvalTimeoutOverride { return approvalTimeoutOverride }
        if let hub = lock.withLock({ self.hub }) { return await hub.settings().approvalTimeoutSec }
        return InstallConfig().approvalTimeoutSec
    }

    /// Paired devices get booleans only. Never prepare an apply, send a diff or expose a file error.
    public func agentConnections() async -> [String: Bool] {
        let timeout = await approvalTimeout()
        var result: [String: Bool] = [:]
        for agent in AgentKind.allCases {
            guard let url = try? targetPath(for: agent) else { continue }
            var info = stat()
            guard stat(url.path, &info) == 0 else {
                if errno == ENOENT { result[agent.rawValue] = false }
                continue
            }
            guard info.st_mode & S_IFMT == S_IFREG else { continue }
            if let cached = lock.withLock({ connections[agent] }),
               cached.inode == info.st_ino, cached.timeout == timeout,
               cached.changeTime.tv_sec == info.st_ctimespec.tv_sec,
               cached.changeTime.tv_nsec == info.st_ctimespec.tv_nsec {
                result[agent.rawValue] = cached.installed
                continue
            }
            guard let (value, _) = try? readSettings(url),
                  let installed = try? plan(agent, value, timeout: timeout, includeDiff: false).plan.alreadyInstalled else { continue }
            result[agent.rawValue] = installed
            lock.withLock {
                connections[agent] = Connection(inode: info.st_ino, changeTime: info.st_ctimespec, timeout: timeout, installed: installed)
            }
        }
        return result
    }

    private func plan(_ agent: AgentKind, _ value: JSONValue, timeout: Int, includeDiff: Bool) throws -> PlannedInstall {
        do {
            if agent == .claude {
                return try InstallPlanner.planned(settings: value, shim: shim, cfg: InstallConfig(approvalTimeoutSec: timeout), includeDiff: includeDiff)
            }
            return try AgentHookPlanner.planned(agent, config: value, hook: agentHookPath, holdSec: timeout, includeDiff: includeDiff)
        } catch {
            throw Self.badRequest(error)
        }
    }

    func preview(agent: AgentKind = .claude) async throws -> InstallPlan {
        let settingsPath = try targetPath(for: agent)
        let timeout = await approvalTimeout()
        let resolved = settingsPath.resolvingSymlinksInPath()
        let (value, stamp) = try readSettings(resolved)
        var planned = try plan(agent, value, timeout: timeout, includeDiff: true)
        planned.plan.settingsPath = settingsPath.path

        var saved: JSONValue?
        var clearSaved = false
        if agent == .claude {
            if let sl = value["statusLine"] {
                if sl["type"]?.stringValue == "command", !(sl["command"]?.stringValue.map { InstallPlanner.runsStatusline($0, shim: shim) } ?? false) {
                    saved = sl
                }
            } else {
                clearSaved = true
            }
        }
        return lock.withLock {
            // The same change to the same file keeps its id, so opening Settings elsewhere doesn't void a reviewed diff.
            let old = pending[agent]
            let unchanged = old?.stamp == stamp && old?.resolved == resolved && old?.planned.newSettings == planned.newSettings
            planned.plan.previewId = (unchanged ? old?.planned.plan.previewId : nil) ?? UUID().uuidString
            pending[agent] = Pending(stamp: stamp, resolved: resolved, planned: planned, savedStatusLine: saved, clearSaved: clearSaved)
            return planned.plan
        }
    }

    // MARK: apply

    func apply(agent: AgentKind = .claude, previewId: String? = nil) async throws -> String {
        _ = try targetPath(for: agent)
        let p = try lock.withLock {
            if let previewId, pending[agent]?.planned.plan.previewId != previewId {
                throw LedgeError(code: .invalidState, message: "preview again")
            }
            guard let plan = pending.removeValue(forKey: agent) else {
                throw LedgeError(code: .invalidState, message: "Preview the install first")
            }
            return plan
        }
        let (_, current) = try readSettings(p.resolved)
        guard current == p.stamp else {
            throw LedgeError(code: .invalidState, message: "settings changed since preview")
        }
        try await deployer?.deploy()
        guard !p.planned.plan.alreadyInstalled else { return "" }

        let backup = try makeBackup(of: p.resolved, stamp: current)
        if agent == .claude {
            if let saved = p.savedStatusLine {
                try atomicWrite(Data((InstallPlanner.canonicalText(saved) + "\n").utf8), to: savedStatuslinePath, mode: 0o600, expected: nil)
            } else if p.clearSaved {
                try? FileManager.default.removeItem(at: savedStatuslinePath)
            }
        }
        let text = InstallPlanner.canonicalText(p.planned.newSettings) + "\n"
        try atomicWrite(Data(text.utf8), to: p.resolved, mode: current.exists ? current.mode : 0o600, expected: current)
        logger.log(.info, "\(agent.rawValue) hooks installed (\(p.planned.plan.changes.count) changes)")
        return backup?.path ?? ""
    }

    // MARK: uninstall

    public func uninstall(agent: AgentKind = .claude) throws {
        let settingsPath = try targetPath(for: agent)
        let resolved = settingsPath.resolvingSymlinksInPath()
        let (value, stamp) = try readSettings(resolved)
        guard stamp.exists else { return }
        let result: InstallPlanner.Uninstalled
        do {
            if agent == .claude {
                let saved = (try? Data(contentsOf: savedStatuslinePath)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
                let savedStatusLine = saved?.objectValue == nil ? nil : saved
                result = try InstallPlanner.uninstalled(settings: value, shim: shim, savedStatusLine: savedStatusLine)
            } else {
                result = try AgentHookPlanner.uninstalled(agent, config: value, hook: agentHookPath)
            }
        } catch {
            throw Self.badRequest(error)
        }
        guard result.changed else { return }

        _ = try makeBackup(of: resolved, stamp: stamp)
        let text = InstallPlanner.canonicalText(result.settings) + "\n"
        try atomicWrite(Data(text.utf8), to: resolved, mode: stamp.mode, expected: stamp)
        if agent == .claude {
            try? FileManager.default.removeItem(at: savedStatuslinePath)
        }
        logger.log(.info, "\(agent.rawValue) hooks uninstalled")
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
        // Foundation accepts UTF-8, UTF-16 and UTF-32. Inspect the same original
        // object text for duplicates before the dictionary decoder loses them.
        let encodings: [String.Encoding] = [.utf8, .utf16LittleEndian, .utf16BigEndian, .utf32LittleEndian, .utf32BigEndian]
        let text = encodings.lazy.compactMap { String(data: data, encoding: $0) }.first { candidate in
            !candidate.utf8.contains(0) && candidate.unicodeScalars.first {
                !$0.properties.isWhitespace && $0.value != 0xFEFF
            } == "{"
        }
        guard let text, !hasRepeatedJSONKey(text) else {
            throw LedgeError(code: .badRequest, message: "Settings must be a JSON object with unique keys")
        }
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

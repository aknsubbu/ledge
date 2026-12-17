import Foundation
import LedgeCore
import LedgeProto

/// Verified `claude` CLI flags and outputs on macOS arm64, 2026-12-01 (`claude --version`: `2.1.334 (Claude Code)`):
///
/// `claude --help` (relevant options & commands):
/// - Usage: `claude [options] [command] [prompt]`
/// - `--bg, --background`: "Start the session in the background and return immediately. Prints the id that `claude attach`, `logs`, `stop` and `rm` take; `claude agents` lists them. With --resume <session-id>, continues that session in the background under the same ID, or starts a copy and says so when the session is already running"
/// - `-r, --resume [value]`: "Resume a conversation by session ID or name, or pick from a list (optionally with a search term)"
/// - Commands: `agents [options]`, `attach <id|name>`, `logs <id|name>`, `rm <id>`, `stop|kill <id>`
///
/// `claude agents --help`:
/// - Usage: `claude agents [options]`
/// - `--all`: "With --json: also include completed background sessions"
/// - `--cwd <path>`: "Show only background sessions started under <path>"
/// - `--json`: "Print active sessions (interactive and background) as a JSON array and exit (for scripts; works without a terminal)"
///
/// Observed `claude --bg` stdout format:
///   Starting background service…
///   backgrounded · d440e3c3 (idle — send a prompt to start)
///     claude agents             list sessions
///     claude attach d440e3c3    open in this terminal
///     claude logs d440e3c3      show recent output
///     claude stop d440e3c3      stop this session
///
/// Observed `claude agents --json --all --cwd <path>` notes:
/// - `kind` distinguishes `"interactive"` (hook-tracked) vs `"background"` (managed)
/// - Background entries use `"state"` (e.g. `"done"`), interactive entries use `"status"` (e.g. `"idle"`)
/// - `startedAt` is Unix milliseconds (normalized to Unix seconds per index §3.7).
public final class ManagedSessionService: LedgeService, @unchecked Sendable {
    public let name = "managed-session"
    static let pollInterval: Duration = .seconds(5)
    static let commandTimeout: TimeInterval = 10

    private let commands: any ManagedCommandRunning
    private let binaryLocator: ClaudeBinaryLocator
    private let directoryChecker: any DirectoryChecking
    private let terminalDriver: any TerminalDriving
    private let externalSink: any ExternalSessionSink
    private let sessionReader: any SessionReading
    private let clock: any LedgeClock
    private let logger: any LedgeLogging
    private let state = State()

    private actor State {
        var pollTask: Task<Void, Never>?
        var watchedDirs: [String] = []
        var sessionsByDir: [String: [Session]] = [:]
        var pendingLaunched: [String: (dir: String, session: Session)] = [:]

        func setPollTask(_ task: Task<Void, Never>?) -> Task<Void, Never>? {
            let prev = pollTask
            pollTask = task
            return prev
        }

        func recordLaunched(dir: String, session: Session?) {
            if !watchedDirs.contains(dir) {
                watchedDirs.append(dir)
            }
            if let session {
                pendingLaunched[session.id] = (dir, session)
            }
        }

        func snapshotDirsAndPending() -> (dirs: [String], pendingIdsByDir: [String: Set<String>]) {
            var pendingByDir: [String: Set<String>] = [:]
            for (id, entry) in pendingLaunched {
                pendingByDir[entry.dir, default: []].insert(id)
            }
            return (watchedDirs, pendingByDir)
        }

        func applyPollResult(dir: String, sessions: [Session], clearedPendingIds: Set<String>) -> [Session] {
            sessionsByDir[dir] = sessions
            for id in clearedPendingIds {
                pendingLaunched[id] = nil
            }
            return mergedSessions()
        }

        private func mergedSessions() -> [Session] {
            var seen: Set<String> = []
            var out: [Session] = []
            for dir in watchedDirs {
                for s in sessionsByDir[dir] ?? [] where seen.insert(s.id).inserted {
                    out.append(s)
                }
            }
            for (_, entry) in pendingLaunched.sorted(by: { $0.key < $1.key }) where seen.insert(entry.session.id).inserted {
                out.append(entry.session)
            }
            return out
        }

        func session(id: String) -> Session? {
            for dir in watchedDirs {
                if let match = sessionsByDir[dir]?.first(where: { $0.id == id }) {
                    return match
                }
            }
            return pendingLaunched[id]?.session
        }
    }

    public convenience init(shared: ClaudeShared = .shared) {
        self.init(
            commands: ProcessManagedCommandRunner(),
            binaryLocator: ClaudeBinaryLocator(),
            directoryChecker: FileManagerDirectoryChecker(),
            terminalDriver: TerminalAppDriver(),
            externalSink: shared.registry,
            sessionReader: shared.registry,
            clock: SystemClock(),
            logger: shared.logger
        )
    }

    public init(
        commands: any ManagedCommandRunning,
        binaryLocator: ClaudeBinaryLocator = ClaudeBinaryLocator(),
        directoryChecker: any DirectoryChecking = FileManagerDirectoryChecker(),
        terminalDriver: any TerminalDriving = TerminalAppDriver(),
        externalSink: any ExternalSessionSink,
        sessionReader: any SessionReading,
        clock: any LedgeClock = SystemClock(),
        logger: any LedgeLogging = NullLogger()
    ) {
        self.commands = commands
        self.binaryLocator = binaryLocator
        self.directoryChecker = directoryChecker
        self.terminalDriver = terminalDriver
        self.externalSink = externalSink
        self.sessionReader = sessionReader
        self.clock = clock
        self.logger = logger
    }

    public func start(hub: Hub) async {
        let clock = clock
        let task = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await clock.sleep(for: Self.pollInterval)
                } catch {
                    return
                }
                if Task.isCancelled { return }
                await self?.poll()
            }
        }
        let previous = await state.setPollTask(task)
        previous?.cancel()
    }

    public func stop() async {
        let task = await state.setPollTask(nil)
        task?.cancel()
    }

    public func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "claude.newSession":
            return try await handleNewSession(params)
        case "claude.inject":
            return try await handleInject(params)
        case "claude.injectImage":
            return try await rejectManagedUnsupported(params, message: "image injection not supported for managed sessions")
        case "claude.interrupt":
            return try await rejectManagedUnsupported(params, message: "interrupt not supported for managed sessions")
        case "claude.focusTerminal":
            return try await rejectManagedUnsupported(params, message: "focus terminal not supported for managed sessions")
        default:
            return nil
        }
    }

    func poll() async {
        let snapshot = await state.snapshotDirsAndPending()
        guard !snapshot.dirs.isEmpty else { return }
        guard let claudeExe = binaryLocator.locate() else { return }

        let now = Int(clock.now().timeIntervalSince1970)
        var latestMerged: [Session]?
        for dir in snapshot.dirs {
            do {
                let result = try await commands.run(
                    claudeExe,
                    ["agents", "--json", "--all", "--cwd", dir],
                    cwd: dir,
                    timeout: Self.commandTimeout
                )
                guard result.status == 0 else {
                    logger.log(.warn, "managed agents poll failed status=\(result.status)")
                    continue
                }
                let parsed = try ClaudeAgentsParser.parse(result.stdout, fallbackCwd: dir, now: now)
                latestMerged = await state.applyPollResult(
                    dir: dir,
                    sessions: parsed,
                    clearedPendingIds: snapshot.pendingIdsByDir[dir] ?? []
                )
            } catch {
                logger.log(.warn, "managed agents poll errored")
            }
        }

        if let latestMerged {
            await externalSink.setExternalSessions(latestMerged)
        }
    }

    // MARK: - Action Handlers

    private func handleNewSession(_ params: Data) async throws -> Data {
        guard let p = try? JSONDecoder().decode(ClaudeNewSessionParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
        do {
            try TerminalValidation.validateDirectory(p.dir)
        } catch {
            throw LedgeError(code: .badRequest, message: "invalid directory")
        }
        guard directoryChecker.isDirectory(p.dir) else {
            throw LedgeError(code: .badRequest, message: "directory does not exist")
        }

        if !p.managed {
            do {
                try await terminalDriver.open(dir: p.dir)
            } catch let err as TerminalError {
                throw mapTerminalError(err)
            } catch {
                throw LedgeError(code: .internal, message: "failed to open terminal session")
            }
            logger.log(.info, "newSession managed=false")
            return try JSONEncoder().encode(ClaudeNewSessionResult(sessionId: nil))
        }

        var args = ["--bg"]
        if let prompt = p.prompt {
            try InjectValidator.validate(prompt)
            try Self.rejectOption(prompt)
            args.append(prompt)
        }
        guard let claudeExe = binaryLocator.locate() else {
            throw LedgeError(code: .unavailable, message: "claude CLI not found")
        }

        let result: CommandResult
        do {
            result = try await commands.run(claudeExe, args, cwd: p.dir, timeout: Self.commandTimeout)
        } catch CommandError.timedOut {
            throw LedgeError(code: .unavailable, message: "claude --bg timed out")
        } catch {
            throw LedgeError(code: .unavailable, message: "failed to launch claude CLI")
        }

        guard result.status == 0 else {
            throw LedgeError(code: .internal, message: "failed to start managed session")
        }

        let stdout = String(data: result.stdout, encoding: .utf8) ?? ""
        let sessionId = Self.parseBgSessionId(from: stdout)
        let now = Int(clock.now().timeIntervalSince1970)
        let pendingSession = sessionId.map { id in
            Session(
                id: id,
                pid: nil,
                tty: nil,
                terminal: .unknown,
                canInject: true,
                cwd: p.dir,
                project: (p.dir as NSString).lastPathComponent,
                branch: nil,
                startedAt: now,
                lastEventAt: now,
                status: p.prompt == nil ? .idle : .working,
                activity: "",
                managed: true
            )
        }
        await state.recordLaunched(dir: p.dir, session: pendingSession)
        logger.log(.info, "newSession managed=true promptBytes=\(p.prompt?.utf8.count ?? 0)")
        return try JSONEncoder().encode(ClaudeNewSessionResult(sessionId: sessionId))
    }

    private func handleInject(_ params: Data) async throws -> Data? {
        guard let p = try? JSONDecoder().decode(ClaudeInjectParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
        guard let session = await resolveManagedSession(id: p.sessionId) else {
            return nil
        }
        try InjectValidator.validate(p.text)
        try Self.rejectOption(p.text)

        switch session.status {
        case .idle, .done:
            break
        case .working:
            guard p.force == true else {
                throw LedgeError(code: .invalidState, message: "session is busy; confirm force to inject")
            }
        case .needsYou:
            throw LedgeError(code: .invalidState, message: "session is awaiting approval")
        }

        guard let claudeExe = binaryLocator.locate() else {
            throw LedgeError(code: .unavailable, message: "claude CLI not found")
        }
        let cwd = session.cwd.isEmpty ? nil : session.cwd
        let result: CommandResult
        do {
            result = try await commands.run(claudeExe, ["--resume", p.sessionId, p.text], cwd: cwd, timeout: Self.commandTimeout)
        } catch CommandError.timedOut {
            throw LedgeError(code: .unavailable, message: "claude resume timed out")
        } catch {
            throw LedgeError(code: .unavailable, message: "failed to run claude CLI")
        }

        guard result.status == 0 else {
            throw LedgeError(code: .internal, message: "failed to send prompt to managed session")
        }
        logger.log(.info, "managed inject bytes=\(p.text.utf8.count)")
        return try JSONEncoder().encode(ClaudeInjectResult(via: .terminal))
    }

    /// The prompt is a bare argv element of the `claude` CLI, so a leading `-` would be read as a flag.
    private static func rejectOption(_ prompt: String) throws {
        guard prompt.unicodeScalars.first != "-" else { throw LedgeError(code: .badRequest, message: "Prompts cannot start with -") }
    }

    private func rejectManagedUnsupported(_ params: Data, message: String) async throws -> Data? {
        guard let p = try? JSONDecoder().decode(SessionIdParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
        guard await isManagedSession(id: p.sessionId) else {
            return nil
        }
        throw LedgeError(code: .unsupported, message: message)
    }

    // MARK: - Helpers

    private func isManagedSession(id: String) async -> Bool {
        if await state.session(id: id) != nil { return true }
        if await sessionReader.isExternal(id: id) { return true }
        return await sessionReader.session(id: id)?.managed == true
    }

    private func resolveManagedSession(id: String) async -> Session? {
        if let local = await state.session(id: id) { return local }
        let isExternal = await sessionReader.isExternal(id: id)
        if let session = await sessionReader.session(id: id) {
            return (isExternal || session.managed == true) ? session : nil
        }
        if isExternal {
            let now = Int(clock.now().timeIntervalSince1970)
            return Session(
                id: id,
                terminal: .unknown,
                canInject: true,
                cwd: "",
                project: "",
                startedAt: now,
                lastEventAt: now,
                status: .idle,
                activity: "",
                managed: true
            )
        }
        return nil
    }

    private func mapTerminalError(_ error: TerminalError) -> LedgeError {
        switch error {
        case .invalidTTY, .invalidDirectory:
            return LedgeError(code: .badRequest, message: "invalid directory")
        case .noMatchingTab:
            return LedgeError(code: .unavailable, message: "no matching terminal tab")
        case .ambiguousTab(let count):
            return LedgeError(code: .unavailable, message: "ambiguous terminal tab (\(count) matches)")
        case .automationDenied:
            return LedgeError(code: .denied, message: "automation permission denied for Terminal")
        case .unsupported:
            return LedgeError(code: .unsupported, message: "operation not supported by this terminal")
        case .blocked:
            return LedgeError(code: .invalidState, message: "session is awaiting approval")
        case .scriptFailed:
            return LedgeError(code: .internal, message: "terminal script failed")
        }
    }

    static func parseBgSessionId(from stdout: String) -> String? {
        for rawLine in stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(rawLine)
            if line.contains("backgrounded"), let dotRange = line.range(of: "·") {
                let tail = line[dotRange.upperBound...].trimmingCharacters(in: .whitespaces)
                if let token = tail.split(whereSeparator: { $0.isWhitespace }).first {
                    let candidate = String(token)
                    if isValidSessionIdToken(candidate) {
                        return candidate
                    }
                }
            }
        }
        for rawLine in stdout.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = rawLine.split(whereSeparator: { $0.isWhitespace })
            if parts.count >= 3, parts[0] == "claude",
               parts[1] == "attach" || parts[1] == "logs" || parts[1] == "stop" {
                let candidate = String(parts[2])
                if isValidSessionIdToken(candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    private static func isValidSessionIdToken(_ token: String) -> Bool {
        !token.isEmpty && token.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }
    }
}

enum ClaudeAgentsParser {
    private struct RawEntry: Decodable {
        let id: String?
        let sessionId: String?
        let pid: Int?
        let cwd: String?
        let kind: String?
        let startedAt: Int?
        let lastEventAt: Int?
        let status: String?
        let state: String?
    }

    static func parse(_ data: Data, fallbackCwd: String, now: Int) throws -> [Session] {
        let entries = try JSONDecoder().decode([RawEntry].self, from: data)
        var out: [Session] = []
        for entry in entries {
            if let kind = entry.kind, kind != "background" {
                continue
            }
            guard let id = entry.id ?? entry.sessionId, !id.isEmpty else {
                continue
            }
            let cwd = (entry.cwd?.isEmpty == false) ? entry.cwd! : fallbackCwd
            let project = (cwd as NSString).lastPathComponent
            let startedAt = normalizeUnixSeconds(entry.startedAt) ?? now
            let lastEventAt = normalizeUnixSeconds(entry.lastEventAt) ?? startedAt
            let status = mapStatus(entry.state ?? entry.status)
            out.append(Session(
                id: id,
                pid: entry.pid,
                tty: nil,
                terminal: .unknown,
                canInject: true,
                cwd: cwd,
                project: project,
                branch: nil,
                startedAt: startedAt,
                lastEventAt: lastEventAt,
                status: status,
                activity: "",
                managed: true
            ))
        }
        return out
    }

    private static func normalizeUnixSeconds(_ raw: Int?) -> Int? {
        guard let raw else { return nil }
        return raw > 10_000_000_000 ? raw / 1000 : raw
    }

    private static func mapStatus(_ raw: String?) -> SessionStatus {
        switch raw?.lowercased() {
        case "running", "working":
            return .working
        case "needs-input", "needs_input", "needsinput", "needsyou", "waiting":
            return .needsYou
        case "done", "finished", "completed":
            return .done
        default:
            return .idle
        }
    }
}

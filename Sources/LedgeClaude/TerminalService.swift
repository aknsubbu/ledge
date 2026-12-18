import Foundation
import LedgeCore
import LedgeProto

/// Handles `claude.inject`, `claude.injectImage`, `claude.interrupt`, and `claude.focusTerminal`
/// for non-managed terminal sessions; publishes `TerminalCapabilities` into `ClaudeShared`.
public final class TerminalService: LedgeService, TerminalCapabilities, @unchecked Sendable {
    public let name = "terminal"

    private let shared: ClaudeShared
    private let sessionReader: any SessionReading
    private let sessionManager: (any SessionManaging)?
    private let drivers: [TerminalKind: any TerminalDriving]
    private let clipboard: any ClipboardWriting
    private let logger: any LedgeLogging
    private let pathsLock = NSLock()
    private var _paths: Paths
    private let hasExplicitPaths: Bool

    public convenience init(shared: ClaudeShared = .shared) {
        self.init(
            shared: shared,
            paths: .fromEnvironment(),
            hasExplicitPaths: false,
            sessionReader: shared.registry,
            sessionManager: shared.registry,
            drivers: [
                .terminalApp: TerminalAppDriver(),
                .iterm: ITermDriver(),
                .tmux: TmuxDriver(),
            ],
            clipboard: PasteboardClipboardWriter(),
            logger: shared.logger
        )
    }

    public init(
        shared: ClaudeShared = .shared,
        paths: Paths,
        sessionReader: (any SessionReading)? = nil,
        sessionManager: (any SessionManaging)? = nil,
        drivers: [TerminalKind: any TerminalDriving] = [
            .terminalApp: TerminalAppDriver(),
            .iterm: ITermDriver(),
            .tmux: TmuxDriver(),
        ],
        clipboard: any ClipboardWriting = PasteboardClipboardWriter(),
        logger: any LedgeLogging = NullLogger()
    ) {
        self.shared = shared
        self._paths = paths
        self.hasExplicitPaths = true
        self.sessionReader = sessionReader ?? shared.registry
        self.sessionManager = sessionManager ?? shared.registry
        self.drivers = drivers
        self.clipboard = clipboard
        self.logger = logger
    }

    private init(
        shared: ClaudeShared,
        paths: Paths,
        hasExplicitPaths: Bool,
        sessionReader: any SessionReading,
        sessionManager: (any SessionManaging)?,
        drivers: [TerminalKind: any TerminalDriving],
        clipboard: any ClipboardWriting,
        logger: any LedgeLogging
    ) {
        self.shared = shared
        self._paths = paths
        self.hasExplicitPaths = hasExplicitPaths
        self.sessionReader = sessionReader
        self.sessionManager = sessionManager
        self.drivers = drivers
        self.clipboard = clipboard
        self.logger = logger
    }

    private var currentPaths: Paths { pathsLock.withLock { _paths } }

    public func start(hub: Hub) async {
        if !hasExplicitPaths {
            pathsLock.withLock { _paths = hub.paths }
        }
        shared.terminalCapabilities = self
    }

    public func stop() async {
        if (shared.terminalCapabilities as AnyObject?) === self {
            shared.terminalCapabilities = nil
        }
    }

    public func canInject(terminal: TerminalKind, tty: String?) -> Bool {
        guard let tty else { return false }
        guard (try? TerminalValidation.validateTTY(tty)) != nil else { return false }
        return drivers[terminal] != nil
    }

    public func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "claude.inject":
            return try await handleInject(params)
        case "claude.injectImage":
            return try await handleInjectImage(params)
        case "claude.interrupt":
            return try await handleInterrupt(params)
        case "claude.focusTerminal":
            return try await handleFocus(params)
        default:
            return nil
        }
    }

    // MARK: Actions

    private func handleInject(_ params: Data) async throws -> Data? {
        guard let p = try? JSONDecoder().decode(ClaudeInjectParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
        guard let session = try await resolveNonManagedSession(id: p.sessionId) else { return nil }
        try InjectValidator.validate(p.text)
        try ensureInjectableStatus(session.status, force: p.force ?? false)
        return try await deliverText(p.text, to: session)
    }

    private func handleInjectImage(_ params: Data) async throws -> Data? {
        guard let p = try? JSONDecoder().decode(ClaudeInjectImageParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
        guard let session = try await resolveNonManagedSession(id: p.sessionId) else { return nil }
        try ensureInjectableStatus(session.status, force: p.force ?? false)

        let canonicalPath = try validateImagePath(p.path)
        let escapedPath = canonicalPath.replacingOccurrences(of: " ", with: "\\ ")
        let text: String
        if let caption = p.caption, !caption.isEmpty {
            text = "\(caption) @\(escapedPath)"
        } else {
            text = "@\(escapedPath)"
        }
        try InjectValidator.validate(text)
        return try await deliverText(text, to: session)
    }

    private func handleInterrupt(_ params: Data) async throws -> Data? {
        guard let p = try? JSONDecoder().decode(SessionIdParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
        guard let session = try await resolveNonManagedSession(id: p.sessionId) else { return nil }
        guard session.status == .working else {
            throw LedgeError(code: .invalidState, message: "session is not working")
        }
        guard session.terminal != .vscode && session.terminal != .unknown else {
            throw LedgeError(code: .unsupported, message: "interrupt not supported for this terminal")
        }
        guard let tty = session.tty, !tty.isEmpty else {
            throw LedgeError(code: .unavailable, message: "session has no tty")
        }
        guard let driver = drivers[session.terminal] else {
            throw LedgeError(code: .unsupported, message: "interrupt not supported for this terminal")
        }
        do {
            try await driver.sendInterrupt(tty: tty)
        } catch let err as TerminalError {
            throw mapTerminalError(err)
        } catch {
            throw LedgeError(code: .internal, message: "terminal interrupt failed")
        }
        logger.log(.info, "interrupt terminal=\(session.terminal.rawValue)")
        // S2: Ctrl-C produces no Stop hook; Ledge sets the session idle itself.
        await sessionManager?.demote(sessionId: session.id)
        return Data("{}".utf8)
    }

    private func handleFocus(_ params: Data) async throws -> Data? {
        guard let p = try? JSONDecoder().decode(SessionIdParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
        guard let session = try await resolveNonManagedSession(id: p.sessionId) else { return nil }
        guard session.terminal != .vscode && session.terminal != .unknown else {
            throw LedgeError(code: .unsupported, message: "focus not supported for this terminal")
        }
        guard let tty = session.tty, !tty.isEmpty else {
            throw LedgeError(code: .unavailable, message: "session has no tty")
        }
        guard let driver = drivers[session.terminal] else {
            throw LedgeError(code: .unsupported, message: "focus not supported for this terminal")
        }
        do {
            try await driver.focus(tty: tty)
        } catch let err as TerminalError {
            throw mapTerminalError(err)
        } catch {
            throw LedgeError(code: .internal, message: "terminal focus failed")
        }
        logger.log(.info, "focus terminal=\(session.terminal.rawValue)")
        return Data("{}".utf8)
    }

    // MARK: Helpers

    private func resolveNonManagedSession(id: String) async throws -> Session? {
        if await sessionReader.isExternal(id: id) { return nil }
        guard let session = await sessionReader.session(id: id) else {
            throw LedgeError(code: .notFound, message: "session not found")
        }
        guard (session.agent ?? .claude) == .claude else {
            throw LedgeError(code: .unsupported, message: "terminal actions require a Claude session")
        }
        if session.managed == true { return nil }
        return session
    }

    private func ensureInjectableStatus(_ status: SessionStatus, force: Bool) throws {
        switch status {
        case .idle, .done:
            return
        case .working:
            guard force else {
                throw LedgeError(code: .invalidState, message: "session is busy; confirm force to inject")
            }
        case .needsYou:
            // Never inject while a permission dialog is open: the CR would confirm option 1.
            throw LedgeError(code: .invalidState, message: "session is awaiting approval")
        }
    }

    /// Fails closed: the session must still exist, be the same process on the same tty, and show no dialog.
    static func stillSafe(_ reader: any SessionReading, typingInto session: Session) async -> Bool {
        guard let now = await reader.session(id: session.id) else { return false }
        return now.status != .needsYou && now.tty == session.tty && (session.pid == nil || now.pid == session.pid)
    }

    private func deliverText(_ text: String, to session: Session) async throws -> Data {
        logger.log(.info, "inject terminal=\(session.terminal.rawValue) bytes=\(text.utf8.count)")
        if session.terminal == .vscode || session.terminal == .unknown {
            clipboard.write(text)
            return try JSONEncoder().encode(ClaudeInjectResult(via: .clipboard))
        }
        guard let tty = session.tty, !tty.isEmpty else {
            throw LedgeError(code: .unavailable, message: "session has no tty")
        }
        guard let driver = drivers[session.terminal] else {
            throw LedgeError(code: .unsupported, message: "terminal driver unavailable")
        }
        do {
            // The status was checked above, but typing takes time: ask again before each keystroke.
            let reader = sessionReader
            try await driver.inject(tty: tty, text: text) { await Self.stillSafe(reader, typingInto: session) }
        } catch let err as TerminalError {
            throw mapTerminalError(err)
        } catch {
            throw LedgeError(code: .internal, message: "terminal injection failed")
        }
        return try JSONEncoder().encode(ClaudeInjectResult(via: .terminal))
    }

    private func validateImagePath(_ rawPath: String) throws -> String {
        guard !rawPath.isEmpty, rawPath.hasPrefix("/") else {
            throw LedgeError(code: .denied, message: "image path not allowed")
        }
        let resolvedURL = URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().standardizedFileURL
        let canonicalPath = resolvedURL.path

        let paths = currentPaths
        let capturesRoot = paths.captures.resolvingSymlinksInPath().standardizedFileURL.path
        let canvasRoot = paths.canvas.resolvingSymlinksInPath().standardizedFileURL.path
        let capturesPrefix = capturesRoot.hasSuffix("/") ? capturesRoot : capturesRoot + "/"
        let canvasPrefix = canvasRoot.hasSuffix("/") ? canvasRoot : canvasRoot + "/"

        guard canonicalPath.hasPrefix(capturesPrefix) || canonicalPath.hasPrefix(canvasPrefix) else {
            throw LedgeError(code: .denied, message: "image path must be inside captures or canvas")
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonicalPath, isDirectory: &isDir), !isDir.boolValue else {
            throw LedgeError(code: .denied, message: "image path is not a regular file")
        }
        let values = try? resolvedURL.resourceValues(forKeys: [.isRegularFileKey])
        guard values?.isRegularFile == true else {
            throw LedgeError(code: .denied, message: "image path is not a regular file")
        }
        return canonicalPath
    }

    private func mapTerminalError(_ error: TerminalError) -> LedgeError {
        switch error {
        case .invalidTTY:
            return LedgeError(code: .badRequest, message: "invalid tty")
        case .invalidDirectory:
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
            return LedgeError(code: .invalidState, message: "session is awaiting approval or has changed")
        case .scriptFailed:
            return LedgeError(code: .internal, message: "terminal script failed")
        }
    }
}

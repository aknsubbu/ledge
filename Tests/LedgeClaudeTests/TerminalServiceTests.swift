import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeClaude

private func makeSession(
    id: String = "s1",
    tty: String? = "/dev/ttys003",
    terminal: TerminalKind = .terminalApp,
    status: SessionStatus = .idle,
    managed: Bool? = nil
) -> Session {
    Session(
        id: id, pid: 1001, tty: tty, terminal: terminal, canInject: false,
        cwd: "/tmp/proj", project: "proj", branch: "main",
        startedAt: 100, lastEventAt: 100, status: status, activity: "",
        managed: managed
    )
}

@Suite struct TerminalServiceTests {
    private func makeRig(
        sessions: [Session] = [],
        externalIds: Set<String> = [],
        driver: FakeTerminalDriver = FakeTerminalDriver(),
        clipboard: FakeClipboard = FakeClipboard(),
        logger: LogSpy = LogSpy()
    ) throws -> (service: TerminalService, driver: FakeTerminalDriver, clipboard: FakeClipboard, manager: FakeSessionManager, paths: Paths, logger: LogSpy) {
        let paths = try makeTestPaths()
        let reader = FakeSessionReader(sessions: sessions, externalIds: externalIds)
        let manager = FakeSessionManager()
        let service = TerminalService(
            shared: ClaudeShared(clock: ManualClock(), logger: logger),
            paths: paths,
            sessionReader: reader,
            sessionManager: manager,
            drivers: [.terminalApp: driver, .iterm: driver, .tmux: driver],
            clipboard: clipboard,
            logger: logger
        )
        return (service, driver, clipboard, manager, paths, logger)
    }

    @Test(arguments: ["claude.inject", "claude.interrupt", "claude.focusTerminal", "claude.injectImage"])
    func codexNeverAcceptsTerminalActions(action: String) async throws {
        var session = makeSession(id: "codex:s1", status: .working)
        session.agent = .codex
        let rig = try makeRig(sessions: [session])
        let params = Data(#"{"sessionId":"codex:s1","text":"hi","path":"/tmp/demo","force":true}"#.utf8)
        await #expect(throws: LedgeError(code: .unsupported, message: "terminal actions require a Claude session")) {
            _ = try await rig.service.handle(action: action, params: params)
        }
        #expect(rig.driver.events.isEmpty)
        #expect(rig.clipboard.written.isEmpty)
    }

    @Test func testBusyWithoutForceIsInvalidState() async throws {
        let rig = try makeRig(sessions: [makeSession(status: .working)])
        let params = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s1", text: "hi"))
        await #expect(throws: LedgeError(code: .invalidState, message: "session is busy; confirm force to inject")) {
            _ = try await rig.service.handle(action: "claude.inject", params: params)
        }
        #expect(rig.driver.events.isEmpty)
    }

    @Test func testBusyWithForceInjects() async throws {
        let rig = try makeRig(sessions: [makeSession(status: .working)])
        let params = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s1", text: "hi", force: true))
        let data = try #require(try await rig.service.handle(action: "claude.inject", params: params))
        let res = try JSONDecoder().decode(ClaudeInjectResult.self, from: data)
        #expect(res.via == .terminal)
        #expect(rig.driver.events == [.inject(tty: "/dev/ttys003", text: "hi")])
    }

    @Test(arguments: [nil, false, true])
    func testNeedsYouAlwaysInvalidState(force: Bool?) async throws {
        let rig = try makeRig(sessions: [makeSession(status: .needsYou)])
        let params = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s1", text: "hi", force: force))
        await #expect(throws: LedgeError(code: .invalidState, message: "session is awaiting approval")) {
            _ = try await rig.service.handle(action: "claude.inject", params: params)
        }
        #expect(rig.driver.events.isEmpty)
    }

    @Test(arguments: [SessionStatus.idle, .done])
    func testIdleAndDoneInject(status: SessionStatus) async throws {
        let rig = try makeRig(sessions: [makeSession(status: status)])
        let params = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s1", text: "run tests"))
        let data = try #require(try await rig.service.handle(action: "claude.inject", params: params))
        let res = try JSONDecoder().decode(ClaudeInjectResult.self, from: data)
        #expect(res.via == .terminal)
        #expect(rig.driver.events == [.inject(tty: "/dev/ttys003", text: "run tests")])
    }

    @Test func testInjectIntoVSCodeSessionGoesToClipboard() async throws {
        let rig = try makeRig(sessions: [makeSession(tty: nil, terminal: .vscode, status: .idle)])
        let params = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s1", text: "summarize"))
        let data = try #require(try await rig.service.handle(action: "claude.inject", params: params))
        let res = try JSONDecoder().decode(ClaudeInjectResult.self, from: data)
        #expect(res.via == .clipboard)
        #expect(rig.clipboard.written == ["summarize"])
        #expect(rig.driver.events.isEmpty)
    }

    @Test func testUnknownTerminalClipboard() async throws {
        let rig = try makeRig(sessions: [makeSession(tty: "/dev/ttys003", terminal: .unknown, status: .done)])
        let params = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s1", text: "hello"))
        let data = try #require(try await rig.service.handle(action: "claude.inject", params: params))
        let res = try JSONDecoder().decode(ClaudeInjectResult.self, from: data)
        #expect(res.via == .clipboard)
        #expect(rig.clipboard.written == ["hello"])
        #expect(rig.driver.events.isEmpty)
    }

    @Test func testNoTtyUnavailable() async throws {
        let rig = try makeRig(sessions: [makeSession(tty: nil, terminal: .terminalApp, status: .idle)])
        let params = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s1", text: "hi"))
        await #expect(throws: LedgeError(code: .unavailable, message: "session has no tty")) {
            _ = try await rig.service.handle(action: "claude.inject", params: params)
        }
    }

    @Test func testTtyInjectionAttemptRejected() async throws {
        let hostile = #"/dev/ttys1" & (do shell script "x") & ""#
        let paths = try makeTestPaths()
        let reader = FakeSessionReader(sessions: [makeSession(tty: hostile, terminal: .terminalApp, status: .idle)])
        let scripts = FakeScriptRunner()
        let service = TerminalService(
            shared: ClaudeShared(clock: ManualClock()),
            paths: paths,
            sessionReader: reader,
            sessionManager: FakeSessionManager(),
            drivers: [.terminalApp: TerminalAppDriver(scripts: scripts)],
            clipboard: FakeClipboard(),
            logger: NullLogger()
        )
        let params = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s1", text: "hi"))
        await #expect(throws: LedgeError.self) {
            _ = try await service.handle(action: "claude.inject", params: params)
        }
        #expect(scripts.scripts.isEmpty)
    }

    @Test func testWrongTtyNoMatchIsUnavailable() async throws {
        let driver = FakeTerminalDriver(errorToThrow: TerminalError.noMatchingTab)
        let rig = try makeRig(sessions: [makeSession(status: .idle)], driver: driver)
        let params = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s1", text: "hi"))
        await #expect(throws: LedgeError(code: .unavailable, message: "no matching terminal tab")) {
            _ = try await rig.service.handle(action: "claude.inject", params: params)
        }
    }

    @Test func testExternalSessionReturnsNil() async throws {
        let ext = makeSession(id: "ext-1", status: .idle, managed: true)
        let rig = try makeRig(sessions: [ext], externalIds: ["ext-1"])
        let injectP = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "ext-1", text: "hi"))
        let imgP = try JSONEncoder().encode(ClaudeInjectImageParams(sessionId: "ext-1", path: "/tmp/x.png"))
        let idP = try JSONEncoder().encode(SessionIdParams(sessionId: "ext-1"))

        #expect(try await rig.service.handle(action: "claude.inject", params: injectP) == nil)
        #expect(try await rig.service.handle(action: "claude.injectImage", params: imgP) == nil)
        #expect(try await rig.service.handle(action: "claude.interrupt", params: idP) == nil)
        #expect(try await rig.service.handle(action: "claude.focusTerminal", params: idP) == nil)
    }

    @Test func testAutomationDeniedMapsToDenied() async throws {
        let driver = FakeTerminalDriver(errorToThrow: TerminalError.automationDenied)
        let rig = try makeRig(sessions: [makeSession(status: .idle)], driver: driver)
        let params = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s1", text: "hi"))
        await #expect(throws: LedgeError(code: .denied, message: "automation permission denied for Terminal")) {
            _ = try await rig.service.handle(action: "claude.inject", params: params)
        }
    }

    @Test func testInjectImageBuildsTextAndRequiresCapturesOrCanvas() async throws {
        let rig = try makeRig(sessions: [makeSession(status: .idle)])
        let fm = FileManager.default
        try fm.createDirectory(at: rig.paths.captures, withIntermediateDirectories: true)
        try fm.createDirectory(at: rig.paths.canvas, withIntermediateDirectories: true)

        let capFile = rig.paths.captures.appendingPathComponent("a.png")
        let canFile = rig.paths.canvas.appendingPathComponent("b.png")
        try Data([0x89, 0x50]).write(to: capFile)
        try Data([0x89, 0x50]).write(to: canFile)

        // Outside captures/canvas
        for bad in ["/etc/passwd", rig.paths.captures.appendingPathComponent("../secret.png").path, rig.paths.captures.path] {
            let p = try JSONEncoder().encode(ClaudeInjectImageParams(sessionId: "s1", path: bad, caption: "look"))
            await #expect(throws: LedgeError.self) {
                _ = try await rig.service.handle(action: "claude.injectImage", params: p)
            }
        }

        // Symlink inside captures pointing outside
        let outside = rig.paths.appSupport.appendingPathComponent("outside.png")
        try Data([0x89, 0x50]).write(to: outside)
        let link = rig.paths.captures.appendingPathComponent("evil.png")
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        let symP = try JSONEncoder().encode(ClaudeInjectImageParams(sessionId: "s1", path: link.path, caption: "look"))
        await #expect(throws: LedgeError.self) {
            _ = try await rig.service.handle(action: "claude.injectImage", params: symP)
        }

        // Valid captures path with caption
        let capP = try JSONEncoder().encode(ClaudeInjectImageParams(sessionId: "s1", path: capFile.path, caption: "look"))
        _ = try await rig.service.handle(action: "claude.injectImage", params: capP)
        let canonicalCap = capFile.resolvingSymlinksInPath().path
        #expect(rig.driver.events.last == .inject(tty: "/dev/ttys003", text: "look @\(canonicalCap)"))

        // Valid canvas path without caption
        let canP = try JSONEncoder().encode(ClaudeInjectImageParams(sessionId: "s1", path: canFile.path))
        _ = try await rig.service.handle(action: "claude.injectImage", params: canP)
        let canonicalCan = canFile.resolvingSymlinksInPath().path
        #expect(rig.driver.events.last == .inject(tty: "/dev/ttys003", text: "@\(canonicalCan)"))
    }

    @Test func testCapabilityPublishedOnStart() async throws {
        let shared = ClaudeShared(clock: ManualClock())
        let service = TerminalService(shared: shared)
        let hub = Hub(paths: try makeTestPaths())
        await service.start(hub: hub)

        let caps = try #require(shared.terminalCapabilities)
        #expect(caps.canInject(terminal: .terminalApp, tty: "/dev/ttys003") == true)
        #expect(caps.canInject(terminal: .tmux, tty: "/dev/ttys003") == true)
        #expect(caps.canInject(terminal: .iterm, tty: "/dev/ttys003") == true)
        #expect(caps.canInject(terminal: .vscode, tty: "/dev/ttys003") == false)
        #expect(caps.canInject(terminal: .unknown, tty: "/dev/ttys003") == false)
        #expect(caps.canInject(terminal: .terminalApp, tty: nil) == false)

        await service.stop()
        #expect(shared.terminalCapabilities == nil)
    }

    @Test func testInjectImageEscapesSpacesAndUnknownActionReturnsNil() async throws {
        let rig = try makeRig(sessions: [makeSession(terminal: .tmux, status: .idle)])
        try FileManager.default.createDirectory(at: rig.paths.captures, withIntermediateDirectories: true)
        let spaceFile = rig.paths.captures.appendingPathComponent("my shot.png")
        try Data([0x89, 0x50]).write(to: spaceFile)

        let p = try JSONEncoder().encode(ClaudeInjectImageParams(sessionId: "s1", path: spaceFile.path, caption: "see"))
        _ = try await rig.service.handle(action: "claude.injectImage", params: p)
        let expectedPath = spaceFile.resolvingSymlinksInPath().path.replacingOccurrences(of: " ", with: "\\ ")
        #expect(rig.driver.events == [.inject(tty: "/dev/ttys003", text: "see @\(expectedPath)")])

        #expect(try await rig.service.handle(action: "claude.newSession", params: Data("{}".utf8)) == nil)
        let missing = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "missing", text: "hi"))
        await #expect(throws: LedgeError(code: .notFound, message: "session not found")) {
            _ = try await rig.service.handle(action: "claude.inject", params: missing)
        }
    }

    @Test func testPromptTextNeverInLogs() async throws {
        let rig = try makeRig(sessions: [makeSession(status: .idle)])
        let secret = "SENTINEL_SECRET_PROMPT_7f3a9c"
        let params = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s1", text: secret))
        _ = try await rig.service.handle(action: "claude.inject", params: params)

        let all = rig.logger.lines.joined(separator: "\n")
        let chars = Array(secret)
        for i in 0...(chars.count - 8) {
            #expect(!all.contains(String(chars[i..<(i + 8)])))
        }
        #expect(rig.logger.lines.contains { $0.contains("bytes=\(secret.utf8.count)") })
    }

    @Test func testFocusTerminal() async throws {
        let rig = try makeRig(sessions: [makeSession(status: .working)])
        let p = try JSONEncoder().encode(SessionIdParams(sessionId: "s1"))
        let res = try await rig.service.handle(action: "claude.focusTerminal", params: p)
        #expect(res == Data("{}".utf8))
        #expect(rig.driver.events == [.focus(tty: "/dev/ttys003")])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1" && ProcessInfo.processInfo.environment["LEDGE_LIVE_TERMINAL"] == "1"))
    func testLiveTerminalAppRoundTrip() async throws {
        // Only runs when explicitly enabled by user in a controlled sandbox terminal.
        guard let tty = ProcessInfo.processInfo.environment["LEDGE_LIVE_TTY"] else { return }
        let driver = TerminalAppDriver()
        try await driver.inject(tty: tty, text: "echo ledge-live-ok")
    }

    @Test func captionCannotStartShellMode() async throws {
        let rig = try makeRig(sessions: [makeSession(status: .idle)])
        try FileManager.default.createDirectory(at: rig.paths.captures, withIntermediateDirectories: true)
        let image = rig.paths.captures.appendingPathComponent("a.png")
        try Data([0x89, 0x50]).write(to: image)
        let params = try JSONEncoder().encode(ClaudeInjectImageParams(sessionId: "s1", path: image.path, caption: "!id"))
        await #expect(throws: LedgeError.self) {
            _ = try await rig.service.handle(action: "claude.injectImage", params: params)
        }
        #expect(rig.driver.events.isEmpty)
    }

    @Test func blockedInjectIsInvalidState() async throws {
        let rig = try makeRig(sessions: [makeSession(status: .idle)], driver: FakeTerminalDriver(errorToThrow: TerminalError.blocked))
        let params = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s1", text: "hi"))
        await #expect(throws: LedgeError(code: .invalidState, message: "session is awaiting approval or has changed")) {
            _ = try await rig.service.handle(action: "claude.inject", params: params)
        }
    }

    @Test func typingStopsWhenTheSessionChangesUnderIt() async {
        var session = makeSession(status: .idle)
        session.pid = 100
        func safe(_ now: Session?) async -> Bool {
            await TerminalService.stillSafe(FakeSessionReader(sessions: now.map { [$0] } ?? []), typingInto: session)
        }
        #expect(await safe(session))
        #expect(await safe(nil) == false)
        var blocked = session; blocked.status = .needsYou
        #expect(await safe(blocked) == false)
        var moved = session; moved.tty = "/dev/ttys009"
        #expect(await safe(moved) == false)
        var replaced = session; replaced.pid = 200
        #expect(await safe(replaced) == false)
    }
}

@Suite struct InterruptGateTests {
    @Test func testInterruptAllowedOnlyWhenWorkingAndDemotesSession() async throws {
        let paths = try makeTestPaths()
        let hub = Hub(paths: paths)
        let shared = ClaudeShared(clock: ManualClock())
        let claude = ClaudeService(shared: shared)
        await claude.start(hub: hub)

        let driver = FakeTerminalDriver()
        let service = TerminalService(
            shared: shared,
            paths: paths,
            drivers: [.terminalApp: driver, .iterm: driver, .tmux: driver],
            clipboard: FakeClipboard(),
            logger: NullLogger()
        )
        await service.start(hub: hub)

        // Start a session in working state
        _ = await claude.hook(hookIngest("UserPromptSubmit", session: "s1", ts: 10, tty: "/dev/ttys003", term: "Apple_Terminal"))
        #expect(await shared.registry.session(id: "s1")?.status == .working)

        let p = try JSONEncoder().encode(SessionIdParams(sessionId: "s1"))
        let res = try await service.handle(action: "claude.interrupt", params: p)
        #expect(res == Data("{}".utf8))
        #expect(driver.events == [.interrupt(tty: "/dev/ttys003")])
        // Since Claude emits no Stop hook after Ctrl-C, Ledge sets the session idle itself.
        #expect(await shared.registry.session(id: "s1")?.status == .idle)

        // Second interrupt when idle must be refused
        await #expect(throws: LedgeError(code: .invalidState, message: "session is not working")) {
            _ = try await service.handle(action: "claude.interrupt", params: p)
        }
        #expect(driver.events.count == 1)
    }

    @Test(arguments: [SessionStatus.idle, .done, .needsYou])
    func testInterruptRefusedUnlessWorking(status: SessionStatus) async throws {
        let paths = try makeTestPaths()
        let driver = FakeTerminalDriver()
        let manager = FakeSessionManager()
        let service = TerminalService(
            shared: ClaudeShared(clock: ManualClock()),
            paths: paths,
            sessionReader: FakeSessionReader(sessions: [makeSession(status: status)]),
            sessionManager: manager,
            drivers: [.terminalApp: driver],
            clipboard: FakeClipboard(),
            logger: NullLogger()
        )
        let p = try JSONEncoder().encode(SessionIdParams(sessionId: "s1"))
        await #expect(throws: LedgeError(code: .invalidState, message: "session is not working")) {
            _ = try await service.handle(action: "claude.interrupt", params: p)
        }
        #expect(driver.events.isEmpty)
        #expect(manager.demoted.isEmpty)
    }

    @Test func testInterruptFailureDoesNotDemoteSession() async throws {
        let paths = try makeTestPaths()
        let driver = FakeTerminalDriver(errorToThrow: TerminalError.noMatchingTab)
        let manager = FakeSessionManager()
        let service = TerminalService(
            shared: ClaudeShared(clock: ManualClock()),
            paths: paths,
            sessionReader: FakeSessionReader(sessions: [makeSession(status: .working)]),
            sessionManager: manager,
            drivers: [.terminalApp: driver],
            clipboard: FakeClipboard(),
            logger: NullLogger()
        )
        let p = try JSONEncoder().encode(SessionIdParams(sessionId: "s1"))
        await #expect(throws: LedgeError(code: .unavailable, message: "no matching terminal tab")) {
            _ = try await service.handle(action: "claude.interrupt", params: p)
        }
        #expect(manager.demoted.isEmpty)
    }

    @Test func testInterruptUnsupportedForVSCode() async throws {
        let paths = try makeTestPaths()
        let service = TerminalService(
            shared: ClaudeShared(clock: ManualClock()),
            paths: paths,
            sessionReader: FakeSessionReader(sessions: [makeSession(terminal: .vscode, status: .working)]),
            sessionManager: FakeSessionManager(),
            drivers: [:],
            clipboard: FakeClipboard(),
            logger: NullLogger()
        )
        let p = try JSONEncoder().encode(SessionIdParams(sessionId: "s1"))
        await #expect(throws: LedgeError(code: .unsupported, message: "interrupt not supported for this terminal")) {
            _ = try await service.handle(action: "claude.interrupt", params: p)
        }
    }
}

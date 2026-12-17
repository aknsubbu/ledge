import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeClaude

private final class FakeManagedCommandRunner: ManagedCommandRunning, @unchecked Sendable {
    struct Call: Sendable, Equatable {
        let exe: String
        let args: [String]
        let cwd: String?
        let timeout: TimeInterval
    }

    private let lock = NSLock()
    private var _calls: [Call] = []
    private var handler: @Sendable (String, [String], String?, TimeInterval) throws -> CommandResult

    init(_ handler: @escaping @Sendable (String, [String], String?, TimeInterval) throws -> CommandResult = { _, _, _, _ in CommandResult(status: 0) }) {
        self.handler = handler
    }

    func setHandler(_ handler: @escaping @Sendable (String, [String], String?, TimeInterval) throws -> CommandResult) {
        lock.withLock { self.handler = handler }
    }

    var calls: [Call] { lock.withLock { _calls } }

    func run(_ exe: String, _ args: [String], cwd: String?, timeout: TimeInterval) async throws -> CommandResult {
        lock.withLock { _calls.append(Call(exe: exe, args: args, cwd: cwd, timeout: timeout)) }
        let h = lock.withLock { handler }
        return try h(exe, args, cwd, timeout)
    }
}

private struct FakeDirectoryChecker: DirectoryChecking {
    let dirs: Set<String>
    func isDirectory(_ path: String) -> Bool { dirs.contains(path) }
}

private final class FakeExternalSessionSink: ExternalSessionSink, @unchecked Sendable {
    private let lock = NSLock()
    private var _updates: [[Session]] = []

    var updates: [[Session]] { lock.withLock { _updates } }
    var latest: [Session] { lock.withLock { _updates.last ?? [] } }

    func setExternalSessions(_ sessions: [Session]) async {
        lock.withLock { _updates.append(sessions) }
    }
}

@Suite struct ManagedSessionServiceTests {
    private static let defaultBinary = "/Users/tester/.local/bin/claude"
    private static let defaultDir = "/Users/me/Dev/ledge"

    private func makeRig(
        dirs: Set<String> = [defaultDir],
        executables: Set<String> = [defaultBinary],
        sessions: [Session] = [],
        externalIds: Set<String> = [],
        driver: FakeTerminalDriver = FakeTerminalDriver(),
        commands: FakeManagedCommandRunner = FakeManagedCommandRunner(),
        clock: ManualClock = ManualClock(),
        logger: LogSpy = LogSpy()
    ) -> (
        service: ManagedSessionService,
        driver: FakeTerminalDriver,
        commands: FakeManagedCommandRunner,
        sink: FakeExternalSessionSink,
        reader: FakeSessionReader,
        clock: ManualClock,
        logger: LogSpy
    ) {
        let sink = FakeExternalSessionSink()
        let reader = FakeSessionReader(sessions: sessions, externalIds: externalIds)
        let locator = ClaudeBinaryLocator(
            homeDirectory: "/Users/tester",
            isExecutable: { executables.contains($0) }
        )
        let service = ManagedSessionService(
            commands: commands,
            binaryLocator: locator,
            directoryChecker: FakeDirectoryChecker(dirs: dirs),
            terminalDriver: driver,
            externalSink: sink,
            sessionReader: reader,
            clock: clock,
            logger: logger
        )
        return (service, driver, commands, sink, reader, clock, logger)
    }

    @Test func testUnmanagedValidatesDirThenOpensViaDriver() async throws {
        let rig = makeRig()
        let params = try JSONEncoder().encode(ClaudeNewSessionParams(dir: Self.defaultDir, managed: false))
        let data = try #require(try await rig.service.handle(action: "claude.newSession", params: params))
        let res = try JSONDecoder().decode(ClaudeNewSessionResult.self, from: data)
        #expect(res.sessionId == nil)
        #expect(data == Data("{}".utf8))
        #expect(rig.driver.events == [.open(dir: Self.defaultDir)])
        #expect(rig.commands.calls.isEmpty)
    }

    @Test(arguments: [
        "/does/not/exist",
        "/Users/me/Dev/ledge/README.md",
        "relative/path",
        "/Users/me/Dev/ledge\n/evil",
    ])
    func testMissingDirAndFilePathAreBadRequest(badDir: String) async throws {
        let rig = makeRig(dirs: [Self.defaultDir])
        for managed in [false, true] {
            let params = try JSONEncoder().encode(ClaudeNewSessionParams(dir: badDir, managed: managed, prompt: "hello"))
            await #expect(throws: LedgeError.self) {
                _ = try await rig.service.handle(action: "claude.newSession", params: params)
            }
            do {
                _ = try await rig.service.handle(action: "claude.newSession", params: params)
                Issue.record("Expected LedgeError.badRequest for \(badDir)")
            } catch let err as LedgeError {
                #expect(err.code == .badRequest)
            }
        }
        #expect(rig.driver.events.isEmpty)
        #expect(rig.commands.calls.isEmpty)
    }

    @Test func testManagedArgvExact() async throws {
        let commands = FakeManagedCommandRunner { _, _, _, _ in
            CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.bgStartStdout.utf8))
        }
        let rig = makeRig(commands: commands)
        let params = try JSONEncoder().encode(
            ClaudeNewSessionParams(dir: Self.defaultDir, managed: true, prompt: "Summarise the repo")
        )
        let data = try #require(try await rig.service.handle(action: "claude.newSession", params: params))
        let res = try JSONDecoder().decode(ClaudeNewSessionResult.self, from: data)
        #expect(res.sessionId == ManagedSessionFixtures.expectedBgSessionId)
        #expect(rig.driver.events.isEmpty)
        #expect(rig.commands.calls == [
            FakeManagedCommandRunner.Call(
                exe: Self.defaultBinary,
                args: ["--bg", "Summarise the repo"],
                cwd: Self.defaultDir,
                timeout: 10
            ),
        ])
    }

    @Test func testManagedWithoutPromptStartsIdleSessionAndRejectsInvalidPrompt() async throws {
        let commands = FakeManagedCommandRunner { _, _, _, _ in
            CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.bgStartStdout.utf8))
        }
        let rig = makeRig(commands: commands)

        // nil prompt launches `claude --bg` (idle background session per verified CLI behavior).
        let nilPrompt = try JSONEncoder().encode(ClaudeNewSessionParams(dir: Self.defaultDir, managed: true))
        let data = try #require(try await rig.service.handle(action: "claude.newSession", params: nilPrompt))
        let res = try JSONDecoder().decode(ClaudeNewSessionResult.self, from: data)
        #expect(res.sessionId == ManagedSessionFixtures.expectedBgSessionId)
        #expect(rig.commands.calls == [
            FakeManagedCommandRunner.Call(exe: Self.defaultBinary, args: ["--bg"], cwd: Self.defaultDir, timeout: 10),
        ])

        // Empty or multi-line prompts are badRequest without invoking claude.
        for bad in ["", "line1\nline2"] {
            let p = try JSONEncoder().encode(ClaudeNewSessionParams(dir: Self.defaultDir, managed: true, prompt: bad))
            do {
                _ = try await rig.service.handle(action: "claude.newSession", params: p)
                Issue.record("Expected badRequest")
            } catch let err as LedgeError {
                #expect(err.code == .badRequest)
            }
        }
        #expect(rig.commands.calls.count == 1)
    }

    @Test func testClaudeBinaryMissingUnavailable() async throws {
        let managedSession = Session(
            id: "d440e3c3", terminal: .unknown, canInject: true, cwd: Self.defaultDir,
            project: "ledge", startedAt: 100, lastEventAt: 100, status: .idle, activity: "", managed: true
        )
        let rig = makeRig(executables: [], sessions: [managedSession], externalIds: ["d440e3c3"])

        let newP = try JSONEncoder().encode(ClaudeNewSessionParams(dir: Self.defaultDir, managed: true, prompt: "hi"))
        do {
            _ = try await rig.service.handle(action: "claude.newSession", params: newP)
            Issue.record("Expected unavailable")
        } catch let err as LedgeError {
            #expect(err.code == .unavailable)
        }

        let injectP = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "d440e3c3", text: "hi"))
        do {
            _ = try await rig.service.handle(action: "claude.inject", params: injectP)
            Issue.record("Expected unavailable")
        } catch let err as LedgeError {
            #expect(err.code == .unavailable)
        }
        #expect(rig.commands.calls.isEmpty)
    }

    @Test func testBinaryLocatorSearchOrder() {
        let expectedOrder = [
            "/Users/tester/.local/bin/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            "/Users/tester/.claude/local/claude",
        ]
        for (idx, path) in expectedOrder.enumerated() {
            let available = Set(expectedOrder.dropFirst(idx))
            let locator = ClaudeBinaryLocator(homeDirectory: "/Users/tester", isExecutable: { available.contains($0) })
            #expect(locator.locate() == path)
        }
        let empty = ClaudeBinaryLocator(homeDirectory: "/Users/tester", isExecutable: { _ in false })
        #expect(empty.locate() == nil)
    }

    @Test func testPollMapsFixtureToSessions() async throws {
        let commands = FakeManagedCommandRunner { _, args, _, _ in
            if args.first == "--bg" {
                return CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.bgStartStdout.utf8))
            }
            if args.first == "agents" {
                return CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.agentsJsonMixed.utf8))
            }
            return CommandResult(status: 1)
        }
        let paths = try makeTestPaths()
        let hub = Hub(paths: paths)
        let rig = makeRig(commands: commands)

        await rig.service.start(hub: hub)
        let newP = try JSONEncoder().encode(ClaudeNewSessionParams(dir: Self.defaultDir, managed: true, prompt: "hello"))
        _ = try await rig.service.handle(action: "claude.newSession", params: newP)

        let slept = await waitUntil { rig.clock.sleeperCount > 0 }
        #expect(slept)
        rig.clock.advance(by: .seconds(5))

        let polled = await waitUntil { !rig.sink.updates.isEmpty }
        #expect(polled)
        await rig.service.stop()

        let agentCalls = rig.commands.calls.filter { $0.args.first == "agents" }
        #expect(agentCalls.count >= 1)
        #expect(agentCalls.first?.args == ["agents", "--json", "--all", "--cwd", Self.defaultDir])

        // Interactive entry is filtered out; only background entry is emitted with normalized unix seconds.
        let sessions = rig.sink.latest
        #expect(sessions.count == 1)
        let s = try #require(sessions.first)
        #expect(s.id == "d440e3c3")
        #expect(s.terminal == .unknown)
        #expect(s.canInject == true)
        #expect(s.managed == true)
        #expect(s.cwd == "/Users/me/Dev/ledge")
        #expect(s.project == "ledge")
        #expect(s.startedAt == 1_796_184_184)
        #expect(s.lastEventAt == 1_796_184_184)
        #expect(s.status == .done)
    }

    @Test func testPollMapsAllStatuses() async throws {
        let commands = FakeManagedCommandRunner { _, args, _, _ in
            if args.first == "--bg" {
                return CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.bgStartStdout.utf8))
            }
            return CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.agentsJsonAllStates.utf8))
        }
        let rig = makeRig(commands: commands)
        let newP = try JSONEncoder().encode(ClaudeNewSessionParams(dir: Self.defaultDir, managed: true, prompt: "go"))
        _ = try await rig.service.handle(action: "claude.newSession", params: newP)
        await rig.service.poll()

        let byId = Dictionary(uniqueKeysWithValues: rig.sink.latest.map { ($0.id, $0) })
        #expect(byId["bg-run1"]?.status == .working)
        #expect(byId["bg-need1"]?.status == .needsYou)
        #expect(byId["bg-done1"]?.status == .done)
        #expect(byId["bg-unk1"]?.status == .idle)
        #expect(byId["bg-need1"]?.startedAt == 1_796_184_185)
    }

    @Test func testRemovedAgentDropsFromSessions() async throws {
        let commands = FakeManagedCommandRunner { _, args, _, _ in
            if args.first == "--bg" {
                return CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.bgStartStdout.utf8))
            }
            return CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.agentsJsonMixed.utf8))
        }
        let rig = makeRig(commands: commands)
        let newP = try JSONEncoder().encode(ClaudeNewSessionParams(dir: Self.defaultDir, managed: true, prompt: "go"))
        _ = try await rig.service.handle(action: "claude.newSession", params: newP)

        await rig.service.poll()
        #expect(rig.sink.latest.map(\.id) == ["d440e3c3"])

        rig.commands.setHandler { _, _, _, _ in
            CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.agentsJsonEmpty.utf8))
        }
        await rig.service.poll()
        #expect(rig.sink.latest.isEmpty)
    }

    @Test func testPollFailureKeepsLastSessionsNoCrash() async throws {
        let commands = FakeManagedCommandRunner { _, args, _, _ in
            if args.first == "--bg" {
                return CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.bgStartStdout.utf8))
            }
            return CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.agentsJsonMixed.utf8))
        }
        let rig = makeRig(commands: commands)
        let newP = try JSONEncoder().encode(ClaudeNewSessionParams(dir: Self.defaultDir, managed: true, prompt: "go"))
        _ = try await rig.service.handle(action: "claude.newSession", params: newP)

        await rig.service.poll()
        #expect(rig.sink.latest.map(\.id) == ["d440e3c3"])

        // Non-zero exit
        rig.commands.setHandler { _, _, _, _ in CommandResult(status: 1, stderr: Data("boom".utf8)) }
        await rig.service.poll()
        #expect(rig.sink.latest.map(\.id) == ["d440e3c3"])

        // Invalid JSON
        rig.commands.setHandler { _, _, _, _ in CommandResult(status: 0, stdout: Data("not-json".utf8)) }
        await rig.service.poll()
        #expect(rig.sink.latest.map(\.id) == ["d440e3c3"])

        // Thrown CommandError
        rig.commands.setHandler { _, _, _, _ in throw CommandError.timedOut("claude") }
        await rig.service.poll()
        #expect(rig.sink.latest.map(\.id) == ["d440e3c3"])
    }

    @Test func testInjectManagedBuildsResumeArgv() async throws {
        let managed = Session(
            id: "d440e3c3", terminal: .unknown, canInject: true, cwd: Self.defaultDir,
            project: "ledge", startedAt: 100, lastEventAt: 100, status: .idle, activity: "", managed: true
        )
        let rig = makeRig(sessions: [managed], externalIds: ["d440e3c3"])

        let secret = "SECRET_MANAGED_PROMPT_99123"
        let p = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "d440e3c3", text: secret))
        let data = try #require(try await rig.service.handle(action: "claude.inject", params: p))
        let res = try JSONDecoder().decode(ClaudeInjectResult.self, from: data)
        #expect(res.via == .terminal)
        #expect(rig.commands.calls == [
            FakeManagedCommandRunner.Call(
                exe: Self.defaultBinary,
                args: ["--resume", "d440e3c3", secret],
                cwd: Self.defaultDir,
                timeout: 10
            ),
        ])
        #expect(!rig.logger.lines.joined(separator: "\n").contains(secret))

        // Multi-line text rejected via InjectValidator without calling claude
        let badP = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "d440e3c3", text: "a\nb"))
        do {
            _ = try await rig.service.handle(action: "claude.inject", params: badP)
            Issue.record("Expected badRequest")
        } catch let err as LedgeError {
            #expect(err.code == .badRequest)
        }
        #expect(rig.commands.calls.count == 1)
    }

    @Test func testInjectManagedEnforcesStatusGates() async throws {
        let working = Session(
            id: "bg-work", terminal: .unknown, canInject: true, cwd: Self.defaultDir,
            project: "ledge", startedAt: 100, lastEventAt: 100, status: .working, activity: "", managed: true
        )
        let needsYou = Session(
            id: "bg-ask", terminal: .unknown, canInject: true, cwd: Self.defaultDir,
            project: "ledge", startedAt: 100, lastEventAt: 100, status: .needsYou, activity: "", managed: true
        )
        let rig = makeRig(sessions: [working, needsYou], externalIds: ["bg-work", "bg-ask"])

        let noForce = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "bg-work", text: "hi"))
        do {
            _ = try await rig.service.handle(action: "claude.inject", params: noForce)
            Issue.record("Expected invalidState")
        } catch let err as LedgeError {
            #expect(err.code == .invalidState)
        }

        let withForce = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "bg-work", text: "hi", force: true))
        _ = try await rig.service.handle(action: "claude.inject", params: withForce)
        #expect(rig.commands.calls.count == 1)

        let askForce = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "bg-ask", text: "hi", force: true))
        do {
            _ = try await rig.service.handle(action: "claude.inject", params: askForce)
            Issue.record("Expected invalidState")
        } catch let err as LedgeError {
            #expect(err.code == .invalidState)
        }
        #expect(rig.commands.calls.count == 1)
    }

    @Test func testInjectForNonExternalIdReturnsNil() async throws {
        let regular = Session(
            id: "s-term", pid: 99, tty: "/dev/ttys003", terminal: .terminalApp, canInject: true,
            cwd: Self.defaultDir, project: "ledge", startedAt: 100, lastEventAt: 100, status: .idle, activity: ""
        )
        let rig = makeRig(sessions: [regular], externalIds: [])

        let injectP = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "s-term", text: "hi"))
        let imgP = try JSONEncoder().encode(ClaudeInjectImageParams(sessionId: "s-term", path: "/tmp/a.png"))
        let idP = try JSONEncoder().encode(SessionIdParams(sessionId: "s-term"))
        let unknownIdP = try JSONEncoder().encode(SessionIdParams(sessionId: "missing"))

        #expect(try await rig.service.handle(action: "claude.inject", params: injectP) == nil)
        #expect(try await rig.service.handle(action: "claude.injectImage", params: imgP) == nil)
        #expect(try await rig.service.handle(action: "claude.interrupt", params: idP) == nil)
        #expect(try await rig.service.handle(action: "claude.focusTerminal", params: idP) == nil)
        #expect(try await rig.service.handle(action: "claude.interrupt", params: unknownIdP) == nil)
        #expect(try await rig.service.handle(action: "claude.decide", params: Data("{}".utf8)) == nil)
    }

    @Test func testInterruptAndFocusAndInjectImageForExternalUnsupported() async throws {
        let managed = Session(
            id: "d440e3c3", terminal: .unknown, canInject: true, cwd: Self.defaultDir,
            project: "ledge", startedAt: 100, lastEventAt: 100, status: .working, activity: "", managed: true
        )
        let rig = makeRig(sessions: [managed], externalIds: ["d440e3c3"])
        let idP = try JSONEncoder().encode(SessionIdParams(sessionId: "d440e3c3"))
        let imgP = try JSONEncoder().encode(ClaudeInjectImageParams(sessionId: "d440e3c3", path: "/tmp/a.png"))

        for (action, payload) in [
            ("claude.interrupt", idP),
            ("claude.focusTerminal", idP),
            ("claude.injectImage", imgP),
        ] {
            do {
                _ = try await rig.service.handle(action: action, params: payload)
                Issue.record("Expected unsupported for \(action)")
            } catch let err as LedgeError {
                #expect(err.code == .unsupported)
            }
        }
    }

    @Test func testMultiDirPollMergesAndPreservesFailingDir() async throws {
        let dirA = "/Users/me/Dev/repoA"
        let dirB = "/Users/me/Dev/repoB"
        let jsonA = """
        [{"id":"bg-a1","cwd":"/Users/me/Dev/repoA","kind":"background","startedAt":1796184184000,"state":"running"}]
        """
        let jsonB = """
        [{"id":"bg-b1","cwd":"/Users/me/Dev/repoB","kind":"background","startedAt":1796184185000,"state":"done"}]
        """
        let commands = FakeManagedCommandRunner { _, args, _, _ in
            if args.first == "--bg" {
                return CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.bgStartStdout.utf8))
            }
            if args == ["agents", "--json", "--all", "--cwd", dirA] {
                return CommandResult(status: 0, stdout: Data(jsonA.utf8))
            }
            if args == ["agents", "--json", "--all", "--cwd", dirB] {
                return CommandResult(status: 0, stdout: Data(jsonB.utf8))
            }
            return CommandResult(status: 1)
        }
        let rig = makeRig(dirs: [dirA, dirB], commands: commands)

        _ = try await rig.service.handle(
            action: "claude.newSession",
            params: JSONEncoder().encode(ClaudeNewSessionParams(dir: dirA, managed: true, prompt: "a"))
        )
        _ = try await rig.service.handle(
            action: "claude.newSession",
            params: JSONEncoder().encode(ClaudeNewSessionParams(dir: dirB, managed: true, prompt: "b"))
        )

        await rig.service.poll()
        #expect(rig.sink.latest.map(\.id) == ["bg-a1", "bg-b1"])

        // Now dirA empties while dirB fails: dirA drops bg-a1, dirB preserves bg-b1.
        rig.commands.setHandler { _, args, _, _ in
            if args == ["agents", "--json", "--all", "--cwd", dirA] {
                return CommandResult(status: 0, stdout: Data("[]".utf8))
            }
            return CommandResult(status: 1)
        }
        await rig.service.poll()
        #expect(rig.sink.latest.map(\.id) == ["bg-b1"])
    }

    @Test func testHubRoutingWithManagedBeforeTerminalService() async throws {
        let paths = try makeTestPaths()
        let clock = ManualClock()
        let hub = Hub(paths: paths, clock: clock)
        let shared = ClaudeShared(clock: clock)
        let claude = ClaudeService(shared: shared)
        let driver = FakeTerminalDriver()
        let commands = FakeManagedCommandRunner { _, args, _, _ in
            if args.first == "--bg" {
                return CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.bgStartStdout.utf8))
            }
            if args.first == "agents" {
                return CommandResult(status: 0, stdout: Data(ManagedSessionFixtures.agentsJsonMixed.utf8))
            }
            return CommandResult(status: 0)
        }
        let locator = ClaudeBinaryLocator(
            homeDirectory: "/Users/tester",
            isExecutable: { $0 == Self.defaultBinary }
        )
        let managed = ManagedSessionService(
            commands: commands,
            binaryLocator: locator,
            directoryChecker: FakeDirectoryChecker(dirs: [Self.defaultDir]),
            terminalDriver: driver,
            externalSink: shared.registry,
            sessionReader: shared.registry,
            clock: clock,
            logger: shared.logger
        )
        let terminal = TerminalService(
            shared: shared,
            paths: paths,
            drivers: [.terminalApp: driver],
            clipboard: FakeClipboard(),
            logger: shared.logger
        )
        await hub.setServices([claude, managed, terminal])
        await claude.start(hub: hub)
        await managed.start(hub: hub)
        await terminal.start(hub: hub)

        // Hook-tracked interactive session (working)
        _ = await claude.hook(hookIngest("UserPromptSubmit", session: "s-int", ts: 10, cwd: Self.defaultDir, tty: "/dev/ttys005", term: "Apple_Terminal"))

        // Managed session launched + polled on 5 s tick
        let newResData = try #require(try await hub.perform(
            action: "claude.newSession",
            params: JSONEncoder().encode(ClaudeNewSessionParams(dir: Self.defaultDir, managed: true, prompt: "check"))
        ))
        let newRes = try JSONDecoder().decode(ClaudeNewSessionResult.self, from: newResData)
        #expect(newRes.sessionId == "d440e3c3")

        #expect(await waitUntil { clock.sleeperCount > 0 })
        clock.advance(by: .seconds(5))
        let sliceReady = await waitUntil {
            (try? await claudeSlice(hub).sessions.contains(where: { $0.id == "d440e3c3" })) ?? false
        }
        #expect(sliceReady)

        // Inject into managed goes to claude --resume; interrupt on managed is unsupported.
        _ = try await hub.perform(
            action: "claude.inject",
            params: JSONEncoder().encode(ClaudeInjectParams(sessionId: "d440e3c3", text: "next step"))
        )
        #expect(commands.calls.last?.args == ["--resume", "d440e3c3", "next step"])
        #expect(driver.events.isEmpty)

        do {
            _ = try await hub.perform(action: "claude.interrupt", params: JSONEncoder().encode(SessionIdParams(sessionId: "d440e3c3")))
            Issue.record("Expected unsupported")
        } catch let err as LedgeError {
            #expect(err.code == .unsupported)
        }

        // Interrupt on interactive session falls through to TerminalService and succeeds.
        _ = try await hub.perform(action: "claude.interrupt", params: JSONEncoder().encode(SessionIdParams(sessionId: "s-int")))
        #expect(driver.events == [.interrupt(tty: "/dev/ttys005")])

        await managed.stop()
        await terminal.stop()
        await claude.stop()
    }

    @Test func managedPromptCannotBeAnOption() async throws {
        let managed = Session(
            id: "d440e3c3", pid: nil, tty: nil, terminal: .unknown, canInject: true, cwd: Self.defaultDir,
            project: "ledge", startedAt: 100, lastEventAt: 100, status: .idle, activity: "", managed: true
        )
        let rig = makeRig(sessions: [managed], externalIds: ["d440e3c3"])
        let newP = try JSONEncoder().encode(ClaudeNewSessionParams(dir: Self.defaultDir, managed: true, prompt: "--dangerously-skip-permissions"))
        let injectP = try JSONEncoder().encode(ClaudeInjectParams(sessionId: "d440e3c3", text: "-\u{0301}h"))
        for (action, params) in [("claude.newSession", newP), ("claude.inject", injectP)] {
            do {
                _ = try await rig.service.handle(action: action, params: params)
                Issue.record("Expected badRequest from \(action)")
            } catch let err as LedgeError {
                #expect(err.code == .badRequest)
            }
        }
        #expect(rig.commands.calls.isEmpty)
    }
}

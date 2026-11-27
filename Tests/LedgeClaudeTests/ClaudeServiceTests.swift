import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeClaude

@Suite struct ClaudeServiceTests {
    func rig(git: FakeGit = FakeGit(), logger: LedgeLogging = LogSpy()) async throws -> (hub: Hub, shared: ClaudeShared, service: ClaudeService) {
        let hub = Hub(paths: try makeTestPaths())
        let shared = ClaudeShared(clock: ManualClock(), logger: logger, git: git, policy: { ApprovalPolicy(timeoutSec: 50, onTimeout: "fallthrough") })
        let service = ClaudeService(shared: shared)
        await service.start(hub: hub)
        return (hub, shared, service)
    }

    @Test func testAllowRoundTripViaHook() async throws {
        let (hub, shared, service) = try await rig()
        let t = Task { await service.hook(hookIngest("PermissionRequest", ts: 100, tool: "Bash", input: bash("ls -la"))) }
        #expect(await waitUntil { await !shared.broker.approvals().isEmpty })
        await shared.registry.flush()
        let s = try await claudeSlice(hub)
        #expect(s.sessions.first?.status == .needsYou)
        #expect(s.approvals.first?.summary == "$ ls -la")
        #expect(s.approvals.first?.state == .pending)
        let id = try #require(s.approvals.first).id
        let params = try JSONEncoder().encode(ClaudeDecideParams(approvalId: id, decision: .allow))
        #expect(try await service.handle(action: "claude.decide", params: params) == Data("{}".utf8))
        #expect(await t.value == HookReply(decision: .allow))
        await shared.registry.flush()
        #expect(try await claudeSlice(hub).sessions.first?.status == .working)
    }

    @Test func testDecideUnknownAndBadParams() async throws {
        let (_, _, service) = try await rig()
        let p = try JSONEncoder().encode(ClaudeDecideParams(approvalId: "nope", decision: .allow))
        await #expect(throws: LedgeError(code: .invalidState, message: "approval is not pending")) { _ = try await service.handle(action: "claude.decide", params: p) }
        await #expect(throws: LedgeError.self) { _ = try await service.handle(action: "claude.decide", params: Data(#"{"approvalId":"x","decision":"maybe"}"#.utf8)) }
        #expect(try await service.handle(action: "other.thing", params: Data("{}".utf8)) == nil)
    }

    @Test(arguments: [
        ("Apple_Terminal", false, TerminalKind.terminalApp), ("iTerm.app", false, .iterm), ("vscode", false, .vscode),
        ("tmux", false, .tmux), ("Apple_Terminal", true, .tmux), ("ghostty", false, .unknown),
    ] as [(String, Bool, TerminalKind)]) func testTerminalMapping(term: String, tmux: Bool, kind: TerminalKind) async throws {
        let (_, shared, service) = try await rig()
        _ = await service.hook(hookIngest("SessionStart", ts: 1, term: term, tmux: tmux))
        #expect(await shared.registry.session(id: "s1")?.terminal == kind)
    }

    @Test func testCanInjectFalseUntilCapabilityThenTrue() async throws {
        let (hub, shared, service) = try await rig()
        _ = await service.hook(hookIngest("SessionStart", ts: 1))
        await shared.registry.flush()
        #expect(try await claudeSlice(hub).sessions.first?.canInject == false)
        shared.terminalCapabilities = FakeCaps(true)
        #expect(await waitUntil { (try? await claudeSlice(hub).sessions.first?.canInject) == true })
    }

    @Test func testProjectAndBranchFromGitRoot() async throws {
        let (_, shared, service) = try await rig(git: FakeGit(map: ["/p/sub": (root: "/p", branch: "feat/x")]))
        _ = await service.hook(hookIngest("SessionStart", ts: 1, cwd: "/p/sub"))
        _ = await service.hook(hookIngest("SessionStart", session: "s2", ts: 1, cwd: "/q/plain"))
        let a = await shared.registry.session(id: "s1"); let b = await shared.registry.session(id: "s2")
        #expect(a?.project == "p"); #expect(a?.branch == "feat/x")
        #expect(b?.project == "plain"); #expect(b?.branch == nil)
    }

    @Test func testGitRootResolverReadsHeadVariants() throws {
        let root = try makeTempDir("git")
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("repo/.git"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("repo/a/b"), withIntermediateDirectories: true)
        try "ref: refs/heads/feat/x\n".write(to: root.appendingPathComponent("repo/.git/HEAD"), atomically: true, encoding: .utf8)
        let r = GitRootResolver()
        let hit = r.resolve(cwd: root.appendingPathComponent("repo/a/b").path)
        #expect(hit?.root == root.appendingPathComponent("repo").path); #expect(hit?.branch == "feat/x")
        // worktree: .git is a file pointing at a gitdir
        try fm.createDirectory(at: root.appendingPathComponent("wt"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("gd"), withIntermediateDirectories: true)
        try "gitdir: \(root.path)/gd\n".write(to: root.appendingPathComponent("wt/.git"), atomically: true, encoding: .utf8)
        try "ref: refs/heads/wt-branch\n".write(to: root.appendingPathComponent("gd/HEAD"), atomically: true, encoding: .utf8)
        #expect(r.resolve(cwd: root.appendingPathComponent("wt").path)?.branch == "wt-branch")
        // detached
        try "0123456789abcdef0123456789abcdef01234567\n".write(to: root.appendingPathComponent("repo/.git/HEAD"), atomically: true, encoding: .utf8)
        #expect(r.resolve(cwd: root.appendingPathComponent("repo").path)?.branch == nil)
        #expect(r.resolve(cwd: root.appendingPathComponent("none").path) == nil)
    }

    @Test func testStatuslineForwardedToSink() async throws {
        let (_, shared, service) = try await rig()
        final class Sink: StatuslineSink, @unchecked Sendable {
            let lock = NSLock(); var got: [StatuslineIngest] = []
            func statusline(_ i: StatuslineIngest) async { lock.withLock { got.append(i) } }
        }
        let sink = Sink()
        shared.statuslineSink = sink
        await service.statusline(StatuslineIngest(payload: .object(["session_id": .string("s1")]), ts: 5))
        #expect(sink.got.count == 1)
    }

    @Test func testMetricsUpdateCreatesUnknownSessionIdleAndKeepsNilFields() async throws {
        let (_, shared, _) = try await rig()
        await shared.registry.update(MetricsUpdate(sessionId: "m1", cwd: "/p", claudePid: 7, tty: "ttys009", contextPct: 12, costUsd: 1.5, ts: 1))
        await shared.registry.update(MetricsUpdate(sessionId: "m1", tokensIn: 100, ts: 2))
        let s = try #require(await shared.registry.session(id: "m1"))
        #expect(s.status == .idle); #expect(s.tty == "/dev/ttys009"); #expect(s.terminal == .unknown)
        #expect(s.contextPct == 12); #expect(s.costUsd == 1.5); #expect(s.tokensIn == 100)
    }

    @Test func testExternalSessionsMergedAndNotInRecords() async throws {
        let (hub, shared, service) = try await rig()
        _ = await service.hook(hookIngest("SessionStart", ts: 1))
        let ext = Session(id: "ext", terminal: .unknown, canInject: false, cwd: "/e", project: "e", startedAt: 1, lastEventAt: 1, status: .working, activity: "bg", managed: true)
        await shared.registry.setExternalSessions([ext])
        await shared.registry.flush()
        #expect(try await claudeSlice(hub).sessions.map(\.id).sorted() == ["ext", "s1"])
        #expect(await shared.registry.records().map(\.id) == ["s1"])
        #expect(await shared.registry.isExternal(id: "ext")); #expect(await !shared.registry.isExternal(id: "s1"))
        #expect(await shared.registry.session(id: "ext")?.managed == true)
        await shared.registry.setExternalSessions([])
        await shared.registry.flush()
        #expect(try await claudeSlice(hub).sessions.map(\.id) == ["s1"])
    }

    @Test func testReapResolvesPendingApprovalsAsResolvedElsewhere() async throws {
        let (hub, shared, service) = try await rig()
        let t = Task { await service.hook(hookIngest("PermissionRequest", ts: 100, tool: "Bash", input: bash("ls"))) }
        #expect(await waitUntil { await !shared.broker.approvals().isEmpty })
        #expect(await shared.registry.records().first?.hasPendingApproval == true)
        await shared.registry.reap(sessionId: "s1", reason: "dead pid")
        #expect(await t.value == HookReply(decision: .none))
        await shared.registry.flush()
        let s = try await claudeSlice(hub)
        #expect(s.sessions.isEmpty); #expect(s.approvals.first?.state == .resolvedElsewhere)
    }

    @Test func testDemoteSetsIdleUnlessPending() async throws {
        let (_, shared, service) = try await rig()
        _ = await service.hook(hookIngest("UserPromptSubmit", ts: 1))
        await shared.registry.demote(sessionId: "s1")
        #expect(await shared.registry.session(id: "s1")?.status == .idle)
    }

    @Test func testNoSecretsInLogs() async throws {
        let spy = LogSpy()
        let (_, shared, service) = try await rig(logger: spy)
        let secret = "SENTINEL_rm_-rf_7f3a9c"
        let t = Task { await service.hook(hookIngest("PermissionRequest", ts: 100, tool: "Bash", input: bash(secret))) }
        #expect(await waitUntil { await !shared.broker.approvals().isEmpty })
        _ = await service.hook(hookIngest("PreToolUse", ts: 90, tool: "Bash", input: bash(secret)))
        try await shared.registry.decide(approvalId: try #require(await shared.broker.approvals().first).id, .allow, interrupt: false)
        _ = await t.value
        let all = spy.lines.joined(separator: "\n")
        let chars = Array(secret)
        for i in 0...(chars.count - 8) { #expect(!all.contains(String(chars[i..<(i + 8)]))) }
        #expect(spy.lines.contains { $0.contains("tool=Bash") && $0.contains("bytes=") })
    }

    @Test func testNoPrintStatementsInClaudeModule() throws {
        var dir = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { dir.deleteLastPathComponent() }
        let src = dir.appendingPathComponent("Sources/LedgeClaude")
        let files = try FileManager.default.contentsOfDirectory(at: src, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            #expect(!text.contains("print("), "\(f.lastPathComponent)")
            #expect(!text.contains("NSLog("), "\(f.lastPathComponent)")
        }
    }
}

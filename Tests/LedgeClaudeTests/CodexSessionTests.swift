import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeClaude

private func codexHook(_ event: String, _ ts: Int, session: String = "s1", tool: String? = nil,
                       input: JSONValue? = nil, extra: [String: JSONValue] = [:]) -> HookIngest {
    var hook = hookIngest(event, session: session, ts: ts, tool: tool, input: input, extra: extra)
    hook.agent = .codex
    return hook
}

@Suite struct CodexSessionTests {
    @Test func lifecycleCoexistsWithClaudeAndNeverUsesItsTerminal() async throws {
        let clock = ManualClock()
        let shared = ClaudeShared(clock: clock, git: FakeGit(map: ["/p": ("/repo", "main")]))
        shared.terminalCapabilities = FakeCaps(true)
        let service = ClaudeService(shared: shared)
        let hub = Hub(paths: try makeTestPaths())
        await service.start(hub: hub)
        let registry = shared.registry
        _ = await service.hook(hookIngest("SessionStart", ts: 1))
        _ = await service.hook(codexHook("SessionStart", 2, extra: ["model": .string("gpt-test")]))
        let start = try #require(await registry.session(id: "codex:s1"))
        #expect(start.agent == .codex && start.status == .idle)
        #expect(start.model == "gpt-test" && start.project == "repo" && start.branch == "main")
        #expect(start.pid == nil && start.tty == nil && !start.canInject)
        #expect(await registry.session(id: "s1")?.canInject == true)
        clock.advance(by: .seconds(5))
        _ = await service.hook(codexHook("UserPromptSubmit", 3, extra: ["prompt": .string("private prompt")]))
        let working = try #require(await registry.session(id: "codex:s1"))
        #expect(working.status == .working && working.activity == "Thinking…")
        #expect(working.startedAt == start.startedAt && working.lastEventAt == start.startedAt + 5)
        _ = await service.hook(codexHook("PreToolUse", 4, tool: "Bash", input: bash("npm\ntest\u{202E}")))
        #expect(await registry.session(id: "codex:s1")?.activity == "$ npm test\u{FFFD}")
        _ = await service.hook(codexHook("PostToolUse", 5, tool: "apply_patch", input: bash("private patch"),
                                         extra: ["tool_response": .string("private response")]))
        await registry.flush()
        let slice = try await claudeSlice(hub)
        #expect(slice.sessions.map(\.id) == ["codex:s1", "s1"])
        #expect(slice.sessions.first?.activity == "Patch finished")
        #expect(slice.approvals.isEmpty)
        _ = await service.hook(codexHook("Stop", 6, extra: ["agent_id": .string("child")]))
        #expect(await registry.session(id: "codex:s1")?.status == .working)
        _ = await service.hook(codexHook("Stop", 7))
        _ = await service.hook(codexHook("PreToolUse", 6))
        #expect(await registry.session(id: "codex:s1")?.status == .done)
        _ = await service.hook(codexHook("UserPromptSubmit", 8))
        _ = await service.hook(codexHook("Interrupt", 9))
        #expect(await registry.session(id: "codex:s1")?.status == .idle)
        _ = await service.hook(codexHook("SessionEnd", 10))
        _ = await service.hook(codexHook("Stop", 8))
        #expect(await registry.session(id: "codex:s1") == nil)
        #expect(await registry.session(id: "s1") != nil)
    }

    @Test func refreshedGitLabelsAreSanitized() async throws {
        let git = FakeGit(map: ["/next": ("/repo\u{202E}name", "topic\u{200B}branch")])
        let registry = ClaudeShared(clock: ManualClock(), git: git).registry
        _ = await registry.ingest(codexHook("SessionStart", 1))
        _ = await registry.ingest(codexHook("UserPromptSubmit", 2, extra: ["cwd": .string("/next")]))
        let session = try #require(await registry.session(id: "codex:s1"))
        #expect(session.project == "repo\u{FFFD}name")
        #expect(session.branch == "topic\u{FFFD}branch")
    }

    @Test func ignoresUnknownEventsAndMissingIds() async {
        let shared = ClaudeShared(clock: ManualClock(), git: FakeGit())
        for hook in [codexHook("Other", 1), codexHook("SessionStart", 2, session: " ")] {
            #expect(await shared.registry.ingest(hook) == nil)
        }
        #expect(await shared.registry.records().isEmpty)
        #expect(await shared.broker.approvals().isEmpty)
    }

    @Test func parallelRequestsStayPendingAcrossToolActivityAndResolveIndependently() async throws {
        let rig = try await AgentApprovalTests.Rig()
        let registry = rig.shared.registry
        let first = rig.hook(.codex, command: "one")
        defer { first.cancel() }
        let one = try await rig.pending("one")
        let second = rig.hook(.codex, command: "two")
        defer { second.cancel() }
        _ = try await rig.pending("two")
        _ = await rig.handler.hook(codexHook("PreToolUse", 3, tool: "Bash", input: bash("pwd")))
        _ = await rig.handler.hook(codexHook("PostToolUse", 4, tool: "Bash", input: bash("pwd")))
        await registry.flush()
        let slice = try await claudeSlice(rig.hub)
        #expect(slice.sessions.count == 1 && slice.sessions.first?.status == .needsYou)
        #expect(slice.approvals.count == 2 && slice.approvals.allSatisfy { $0.state == .pending })
        #expect(await registry.records().first?.hasPendingApproval == true)
        try await rig.decide(one, .allow)
        #expect(await first.value.decision == .allow)
        #expect(await registry.session(id: one.sessionId)?.status == .needsYou)
        second.cancel()
        #expect(await second.value.decision == .none)
        #expect(await waitUntil { await registry.session(id: one.sessionId)?.status == .working })
    }

    @Test(arguments: ["Interrupt", "Stop", "SessionEnd"])
    func closingTurnReleasesOnlyCodexRequests(event: String) async throws {
        let rig = try await AgentApprovalTests.Rig()
        let claude = rig.hook(nil, command: "claude")
        defer { claude.cancel() }
        let claudeRequest = try await rig.pending("claude")
        let codex = rig.hook(.codex, command: "codex")
        defer { codex.cancel() }
        let codexRequest = try await rig.pending("codex")
        _ = await rig.handler.hook(codexHook(event, 2))
        let approvals = await rig.shared.broker.approvals()
        #expect(approvals.first { $0.id == claudeRequest.id }?.state == .pending)
        #expect(approvals.first { $0.id == codexRequest.id }?.state == .resolvedElsewhere)
        #expect(await codex.value.decision == .none)
    }

    @Test func timeoutClearsNeedsYouAndSilentSessionsAreReaped() async throws {
        let clock = ManualClock()
        let shared = ClaudeShared(clock: clock, git: FakeGit())
        let request = codexHook("PermissionRequest", 1, tool: "Bash", input: bash("pwd"))
        let held = try #require(await shared.registry.ingest(request))
        #expect(await shared.registry.session(id: "codex:s1")?.status == .needsYou)
        try #require(await waitUntil { clock.sleeperCount > 0 })
        clock.advance(by: .seconds(ApprovalPolicy.default.timeoutSec))
        #expect(await waitUntil { await shared.registry.session(id: "codex:s1")?.status == .working })
        #expect(await shared.broker.approvals().first { $0.id == held.id }?.state == .expired)
        let reaper = ReaperService(manager: shared.registry, inspector: FakeInspector(), clock: clock)
        clock.advance(by: .seconds(ReaperService.silentReapAfter))
        await reaper.tick()
        #expect(await shared.registry.records().isEmpty)
    }
}

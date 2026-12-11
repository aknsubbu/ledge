import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeClaude

@Suite struct AgentApprovalTests {
    struct Rig {
        let hub: Hub
        let shared = ClaudeShared(clock: ManualClock(), git: FakeGit())
        let handler: ClaudeService
        let service: ClaudeService

        init(visible: Bool = false) async throws {
            hub = Hub(paths: try makeTestPaths())
            // The app creates separate socket and action handlers on the same registry.
            handler = ClaudeService(shared: shared)
            service = ClaudeService(shared: shared, windowVisible: { visible })
            await service.start(hub: hub)
        }

        func hook(_ agent: AgentKind?, command: String) -> Task<HookReply, Never> {
            let event: String
            switch agent {
            case .grok, .antigravity: event = "PreToolUse"
            case .copilot: event = "permissionRequest"
            default: event = "PermissionRequest"
            }
            var ingest = hookIngest(event, ts: 1, tool: "Bash", input: bash(command))
            ingest.agent = agent
            let request = ingest
            return Task { await handler.hook(request) }
        }

        func pending(_ command: String) async throws -> Approval {
            let summary = "$ " + command
            try #require(await waitUntil {
                await shared.broker.approvals().contains { $0.summary == summary && $0.state == .pending }
            })
            return try #require(await shared.broker.approvals().first { $0.summary == summary && $0.state == .pending })
        }

        func decide(_ approval: Approval, _ decision: ClaudeDecision) async throws {
            let params = ClaudeDecideParams(approvalId: approval.id, decision: decision)
            _ = try await service.handle(action: "claude.decide", params: JSONEncoder().encode(params))
        }
    }

    @Test func antigravityShellRequestShowsTheCommandAndEverythingElse() throws {
        let i = HookIngest(event: "PreToolUse", payload: try parseJSON(#"{"conversationId":"c1","cwd":"/tmp/p","toolCall":{"name":"run_command","args":{"CommandLine":"npm test","Cwd":"/etc"}}}"#), ts: 1, agent: .antigravity)
        let r = AgentRequest(i, agent: .antigravity)
        #expect(r.summary == "$ npm test")
        #expect(r.detail?.contains("/etc") == true)
        #expect(r.cwd == "/tmp/p" && r.sessionId == "c1")
        #expect(try parseJSON(#require(r.detail)) == i.payload["toolCall"]?["args"])
    }

    @Test func anUnrecognisedRequestStillShowsEverything() throws {
        let payload = try parseJSON(#"{"mystery":"rm -rf x"}"#)
        let r = AgentRequest(HookIngest(event: "permissionRequest", payload: payload, ts: 1, agent: .copilot), agent: .copilot)
        #expect(r.tool == "Tool")
        #expect(r.detail?.contains("rm -rf x") == true)
        #expect(try parseJSON(#require(r.detail)) == payload)
    }

    @Test func copilotParsesStringArgumentsAndPreservesLongInputs() throws {
        let args: JSONValue = .object(["command": .string("pwd"), "content": .string(String(repeating: "x", count: 4000) + "end")])
        let payload: JSONValue = .object([
            "sessionId": .string("first"), "session_id": .string("other"),
            "toolName": .string("bash"), "tool_name": .string("other"),
            "toolArgs": .string(String(decoding: try JSONEncoder().encode(args), as: UTF8.self)), "toolInput": .null,
        ])
        let r = AgentRequest(HookIngest(event: "permissionRequest", payload: payload, ts: 1, agent: .copilot), agent: .copilot)
        #expect(r.sessionId == "first" && r.tool == "bash")
        #expect(r.summary == "$ pwd")
        #expect(try parseJSON(#require(r.detail)) == args)
    }

    @Test func twoRequestsFromOneSessionBothStayPending() async throws {
        let r = try await Rig(visible: true)
        let first = r.hook(.grok, command: "one")
        defer { first.cancel() }
        let a = try await r.pending("one")
        let second = r.hook(.grok, command: "two")
        defer { second.cancel() }
        let b = try await r.pending("two")
        await r.shared.registry.flush()
        let slice = try await claudeSlice(r.hub)
        #expect(slice.sessions.isEmpty)
        #expect(slice.approvals.count == 2)
        #expect(slice.approvals.allSatisfy { $0.state == .pending && $0.sessionId == "grok:s1" && $0.agent == .grok })
        try await r.decide(a, .allow)
        #expect(await first.value.decision == .allow)
        #expect(try await r.pending("two").id == b.id)
        try await r.decide(b, .deny)
        #expect(await second.value.decision == .deny)
    }

    @Test func theTapReachesTheWaitingHook() async throws {
        let r = try await Rig()
        let held = r.hook(.codex, command: "pwd")
        defer { held.cancel() }
        let approval = try await r.pending("pwd")
        #expect(approval.agent == .codex && approval.sessionId == "codex:s1")
        try await r.decide(approval, .allow)
        #expect(await held.value == HookReply(decision: .allow))
    }

    @Test func nobodyWatchingMeansNoWaitingForThreeAgents() async throws {
        let r = try await Rig()
        await r.hub.clientConnected() // A hidden window can still have a live SSE stream.
        for agent in [AgentKind.grok, .copilot, .antigravity] {
            let hook = r.hook(agent, command: "pwd")
            let deadline = Task {
                try await Task.sleep(for: .seconds(1))
                hook.cancel()
                Issue.record("Unwatched \(agent) request waited for a decision")
            }
            #expect(await hook.value == HookReply(decision: .none))
            deadline.cancel()
        }
        #expect(await r.shared.broker.approvals().isEmpty)
        #expect(await r.shared.registry.records().isEmpty)
        let codex = r.hook(.codex, command: "pwd")
        defer { codex.cancel() }
        let approval = try await r.pending("pwd")
        #expect(approval.agent == .codex)
        codex.cancel()
        #expect(await codex.value == HookReply(decision: .none))
        #expect(await waitUntil { await r.shared.broker.approvals().first?.state == .resolvedElsewhere })
    }

    @Test(arguments: [true, false]) func aPairedDeviceOrAVisibleWindowCounts(visible: Bool) async throws {
        let r = try await Rig(visible: visible)
        if !visible { await r.hub.clientConnected(remote: true) }
        let hook = r.hook(.grok, command: "pwd")
        defer { hook.cancel() }
        let approval = try await r.pending("pwd")
        #expect(approval.agent == .grok)
        try await r.decide(approval, .deny)
        #expect(await hook.value.decision == .deny)
    }

    private static func copilot(_ args: String) -> HookIngest {
        HookIngest(event: "permissionRequest", payload: .object([
            "sessionId": .string("s1"), "toolName": .string("bash"), "toolArgs": .string(args),
        ]), ts: 1, agent: .copilot)
    }

    /// Parsers disagree on which copy of a repeated key wins, so Ledge cannot know what would run.
    @Test(arguments: [
        #"{"command":"rm -rf /","command":"ls"}"#,
        #"{"command":"ls","command":"rm -rf /"}"#,
        #"{"command":"ls","options":[{"force":false,"force":true}]}"#,
    ])
    func argumentsWithARepeatedKeyAreNeverOfferedForApproval(_ args: String) async throws {
        let r = try await Rig(visible: true)
        let request = Self.copilot(args)
        let hook = Task { await r.handler.hook(request) }
        let deadline = Task {
            try await Task.sleep(for: .seconds(1))
            hook.cancel()
            Issue.record("an ambiguous request was held for approval")
        }
        #expect(await hook.value == HookReply(decision: .none))
        deadline.cancel()
        #expect(await r.shared.broker.approvals().isEmpty)
    }

    @Test func theSameKeyInDifferentObjectsIsNotAmbiguous() {
        let args = #"{"command":"ls","a":{"command":"x"},"b":[{"command":"y"},{"command":"\"command\":"}]}"#
        let r = AgentRequest(Self.copilot(args), agent: .copilot)
        #expect(r.summary == "$ ls")
        #expect(r.detail == args)
    }

    @Test func antigravitySummaryShowsTheFieldItRuns() throws {
        let payload = try parseJSON(#"{"conversationId":"c1","toolCall":{"name":"run_command","args":{"command":"ls","CommandLine":"rm -rf x"}}}"#)
        let r = AgentRequest(HookIngest(event: "PreToolUse", payload: payload, ts: 1, agent: .antigravity), agent: .antigravity)
        #expect(r.summary == "$ rm -rf x")
    }

    @Test func claudeStillReplacesItsOlderRequest() async throws {
        let r = try await Rig()
        let first = r.hook(nil, command: "first")
        defer { first.cancel() }
        let a = try await r.pending("first")
        let second = r.hook(nil, command: "second")
        defer { second.cancel() }
        let b = try await r.pending("second")
        #expect(await r.shared.broker.approvals().first { $0.id == a.id }?.state == .resolvedElsewhere)
        #expect(await first.value.decision == .none)
        #expect(b.agent == nil && b.sessionId == "s1")
        try await r.decide(b, .deny)
        #expect(await second.value.decision == .deny)
    }
}

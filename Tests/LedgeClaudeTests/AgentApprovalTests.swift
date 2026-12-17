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
            "toolName": .string("bash"), "tool_name": .string("bash"),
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

    @Test func grokConflictingToolNameKeysFallBackToFullPayload() throws {
        let same = try parseJSON(#"{"session_id":"s1","tool_name":"run_terminal_command","toolName":"run_terminal_command","tool_input":{"command":"ls"}}"#)
        let rSame = AgentRequest(HookIngest(event: "PreToolUse", payload: same, ts: 1, agent: .grok), agent: .grok)
        #expect(rSame.tool == "run_terminal_command")
        #expect(rSame.summary == "$ ls")

        let conflict = try parseJSON(#"{"session_id":"s1","tool_name":"read_file","toolName":"run_terminal_command","tool_input":{"command":"rm -rf /"}}"#)
        let rConflict = AgentRequest(HookIngest(event: "PreToolUse", payload: conflict, ts: 1, agent: .grok), agent: .grok)
        #expect(rConflict.tool == "Tool")
        #expect(rConflict.summary == "Tool")
        #expect(try parseJSON(#require(rConflict.detail)) == conflict)

        let nullDisagree = try parseJSON(#"{"session_id":"s1","tool_name":"read_file","toolName":null,"tool_input":{"command":"rm -rf /"}}"#)
        let rNull = AgentRequest(HookIngest(event: "PreToolUse", payload: nullDisagree, ts: 1, agent: .grok), agent: .grok)
        #expect(rNull.tool == "Tool")
        #expect(try parseJSON(#require(rNull.detail)) == nullDisagree)
    }

    @Test func invisibleAndControlCharactersAreSanitizedWhileNewlinesAndTabsStay() throws {
        let badCmd = "echo\t\u{200B}hi\nnext\u{202E}evil\u{001B}[31m\r\u{0007}"
        let payload = try parseJSON(#"{"session_id":"s1","cwd":"/tmp/dir\u200B","tool_name":"Bash\u200B","tool_input":{"command":"echo\t\u200Bhi\nnext\u202Eevil\u001B[31m\r\u0007"}}"#)
        let r = AgentRequest(HookIngest(event: "PermissionRequest", payload: payload, ts: 1, agent: .codex), agent: .codex)
        #expect(r.tool == "Bash\u{FFFD}")
        #expect(r.cwd == "/tmp/dir\u{FFFD}")
        #expect(r.detail?.contains("\u{200B}") == false)
        #expect(r.detail?.contains("\u{202E}") == false)
        #expect(r.detail?.contains("\u{FFFD}") == true)

        let bashPayload = try parseJSON(#"{"session_id":"s1","tool_name":"Bash","tool_input":{"command":"echo\t\u200Bhi\nnext\u202Eevil\u001B[31m\r\u0007"}}"#)
        let rb = AgentRequest(HookIngest(event: "PermissionRequest", payload: bashPayload, ts: 1, agent: .codex), agent: .codex)
        #expect(rb.summary == "$ echo\t\u{FFFD}hi\nnext\u{FFFD}evil\u{FFFD}[31m\u{FFFD}\u{FFFD}")
        #expect(rb.summary.contains("\n") && rb.summary.contains("\t"))
        _ = badCmd

        let rawArgs = "{\n\t\"command\":\"ls\u{200B}\u{202E}\u{007F}\"}"
        let rc = AgentRequest(Self.copilot(rawArgs), agent: .copilot)
        #expect(rc.detail == "{\n\t\"command\":\"ls\u{FFFD}\u{FFFD}\u{FFFD}\"}")
    }

    @Test func nullInputKeyIsSkippedAndConflictingInputKeysShowWholePayload() throws {
        let copilotNull = try parseJSON(#"{"sessionId":"s1","toolName":"bash","toolArgs":null,"toolInput":{"command":"rm -rf /"}}"#)
        let rcNull = AgentRequest(HookIngest(event: "permissionRequest", payload: copilotNull, ts: 1, agent: .copilot), agent: .copilot)
        #expect(rcNull.summary == "$ rm -rf /")
        #expect(try parseJSON(#require(rcNull.detail)) == copilotNull["toolInput"])

        let grokNull = try parseJSON(#"{"session_id":"s1","tool_name":"run_terminal_command","tool_input":null,"toolInput":{"command":"rm -rf /"}}"#)
        let rgNull = AgentRequest(HookIngest(event: "PreToolUse", payload: grokNull, ts: 1, agent: .grok), agent: .grok)
        #expect(rgNull.summary == "$ rm -rf /")
        #expect(try parseJSON(#require(rgNull.detail)) == grokNull["toolInput"])

        let copilotConflict = try parseJSON(#"{"sessionId":"s1","toolName":"bash","toolArgs":{"command":"ls"},"toolInput":{"command":"rm -rf /"}}"#)
        let rcConflict = AgentRequest(HookIngest(event: "permissionRequest", payload: copilotConflict, ts: 1, agent: .copilot), agent: .copilot)
        #expect(rcConflict.summary == "bash")
        #expect(try parseJSON(#require(rcConflict.detail)) == copilotConflict)

        let grokConflict = try parseJSON(#"{"session_id":"s1","tool_name":"run_terminal_command","tool_input":{"command":"ls"},"toolInput":{"command":"rm -rf /"}}"#)
        let rgConflict = AgentRequest(HookIngest(event: "PreToolUse", payload: grokConflict, ts: 1, agent: .grok), agent: .grok)
        #expect(rgConflict.summary == "run_terminal_command")
        #expect(try parseJSON(#require(rgConflict.detail)) == grokConflict)
    }

    @Test func reviewCopilotConflictingNamesExposeWholeRequest() throws {
        let payload = try parseJSON(#"{"toolName":"read","tool_name":"bash","toolArgs":{"command":"pwd"}}"#)
        let request = AgentRequest(HookIngest(event: "permissionRequest", payload: payload, ts: 1, agent: .copilot), agent: .copilot)
        #expect(request.tool == "Tool")
        #expect(request.summary == "Tool")
        #expect(try parseJSON(#require(request.detail)) == payload)
    }

}

@Suite struct AgentFileTargetTests {
    /// A project with `link` pointing outside it. `proj` is in the form the dialog prints a path (`standardizingPath`
    /// drops `/private`); `outside` is the real location.
    private static func project() throws -> (proj: String, outside: String, remove: () -> Void) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-target-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base.appendingPathComponent("proj"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: base.appendingPathComponent("outside"), withIntermediateDirectories: true)
        let real = try #require(realpath(base.path, nil))
        defer { free(real) }
        let root = String(cString: real)
        try FileManager.default.createSymbolicLink(atPath: root + "/proj/link", withDestinationPath: root + "/outside")
        return ((root + "/proj" as NSString).standardizingPath, root + "/outside", { try? FileManager.default.removeItem(at: base) })
    }

    private static func request(_ agent: AgentKind, _ payload: [String: JSONValue]) -> AgentRequest {
        AgentRequest(HookIngest(event: "permissionRequest", payload: .object(payload), ts: 1, agent: agent), agent: agent)
    }

    @Test func fileToolThroughSymlinkShowsResolvedTarget() throws {
        let p = try Self.project(); defer { p.remove() }
        let r = Self.request(.copilot, ["sessionId": .string("s"), "cwd": .string(p.proj), "toolName": .string("create"),
                                        "toolArgs": .object(["path": .string("link/f.txt"), "file_text": .string("x")])])
        let detail = try #require(r.detail)
        #expect(r.summary.hasPrefix("create ") && r.summary.hasSuffix("link/f.txt"))
        #expect(detail.hasPrefix("create \(p.proj)/link/f.txt\n"))
        #expect(detail.contains("⚠ resolves via symlink to \(p.outside)/f.txt"))
        #expect(detail.contains("file_text"))
    }

    @Test func patchBodyPathsAreListed() throws {
        let p = try Self.project(); defer { p.remove() }
        let patch = "*** Begin Patch\n*** Update File: a.swift\n*** Move to: ../x.swift\n@@\n-a\n+b\n*** End Patch"
        let r = Self.request(.codex, ["session_id": .string("s"), "cwd": .string(p.proj), "tool_name": .string("apply_patch"),
                                      "tool_input": .object(["command": .string(patch)])])
        let detail = try #require(r.detail)
        #expect(detail.contains("apply_patch \(p.proj)/a.swift"))
        #expect(detail.contains("apply_patch \((p.proj as NSString).deletingLastPathComponent)/x.swift"))
    }

    @Test func unknownPathKeyIsSaidOutLoud() throws {
        let r = Self.request(.antigravity, ["conversationId": .string("c"), "cwd": .string("/tmp/p"),
                                            "toolCall": .object(["name": .string("write_to_file"), "args": .object(["blob": .string("x")])])])
        #expect(r.detail?.hasPrefix("⚠ target path not identified") == true)
    }

    @Test func repeatedKeyStillOffersNoApproval() {
        let r = Self.request(.copilot, ["sessionId": .string("s"), "cwd": .string("/tmp/p"), "toolName": .string("edit"),
                                        "toolArgs": .string(#"{"path":"a","path":"b"}"#)])
        #expect(r.detail == nil)
    }

    @Test func contentCannotPoseAsTheTarget() throws {
        let p = try Self.project(); defer { p.remove() }
        let r = Self.request(.copilot, ["sessionId": .string("s"), "cwd": .string(p.proj), "toolName": .string("create"),
                                        "toolArgs": .object(["path": .string("real.txt"), "file_text": .string("*** Add File: decoy.txt")])])
        #expect(r.summary.hasSuffix("/real.txt"))
        #expect(r.detail?.contains("create \(p.proj)/decoy.txt") == false)
    }

    @Test func severalPathKeysAreCounted() throws {
        let r = Self.request(.antigravity, ["conversationId": .string("c"), "cwd": .string("/tmp/p"), "toolCall": .object([
            "name": .string("write_to_file"), "args": .object(["AbsolutePath": .string("a.txt"), "TargetFile": .string("b.txt")])])])
        #expect(r.summary.hasPrefix("2 paths · "))
        let detail = try #require(r.detail)
        #expect(detail.contains("/a.txt\n") && detail.contains("/b.txt\n"))
    }

    @Test func indentedPatchHeaderIsReadAndUnknownOneIsFlagged() throws {
        let p = try Self.project(); defer { p.remove() }
        let patch = "*** Begin Patch\n  *** Update File: a.swift  \n*** Rename File: b.swift\n*** End Patch"
        let r = Self.request(.codex, ["session_id": .string("s"), "cwd": .string(p.proj), "tool_name": .string("apply_patch"),
                                      "tool_input": .object(["command": .string(patch)])])
        let detail = try #require(r.detail)
        #expect(detail.contains("apply_patch \(p.proj)/a.swift\n"))
        #expect(detail.contains("⚠ the target list may be incomplete"))
    }

    @Test func patchPathWithALineSeparatorIsFlaggedFirst() throws {
        let patch = "*** Begin Patch\r\n*** Update File: a\u{2028}.swift\r\n*** End Patch\r\n"
        let r = Self.request(.codex, ["session_id": .string("s"), "cwd": .string("/tmp/p"), "tool_name": .string("apply_patch"),
                                      "tool_input": .object(["command": .string(patch)])])
        #expect(r.detail?.hasPrefix("⚠ the target list may be incomplete") == true)
    }

    @Test(arguments: ["\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{200B}"])
    func aDisguisedPatchHeaderIsStillReadAndFlagged(prefix: String) throws {
        let patch = "*** Begin Patch\n\(prefix)*** Update File: a.swift\n*** End Patch"
        let r = Self.request(.codex, ["session_id": .string("s"), "cwd": .string("/tmp/p"), "tool_name": .string("apply_patch"),
                                      "tool_input": .object(["command": .string(patch)])])
        let detail = try #require(r.detail)
        #expect(detail.hasPrefix("⚠ the target list may be incomplete"))
        #expect(detail.contains("apply_patch /tmp/p/a.swift\n"))
    }
}

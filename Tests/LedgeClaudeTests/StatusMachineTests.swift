import Foundation
import Testing
import LedgeProto
@testable import LedgeClaude

@Suite struct StatusMachineTests {
    struct Row: Sendable, CustomTestStringConvertible {
        var name: String
        var state: SessionState?
        var event: ClaudeEvent
        var pending = false
        var status: SessionStatus?          // nil => no upsert expected
        var activity: String?
        var effect: ApprovalEffect
        var testDescription: String { name }
    }
    static let working = SessionState(status: .working, activity: "$ ls", lastTs: 5)
    static let done = SessionState(status: .done, activity: "x", lastTs: 5)
    static func ev(_ k: ClaudeEventKind, agent: String? = nil, tool: String? = nil, input: JSONValue? = nil, msg: String? = nil) -> ClaudeEvent {
        ClaudeEvent(kind: k, sessionId: "s", agentId: agent, cwd: "/p", tool: tool, toolInput: input, lastAssistantMessage: msg)
    }
    static let rows: [Row] = [
        Row(name: "SessionStart -> idle", state: nil, event: ev(.sessionStart), status: .idle, effect: .none),
        Row(name: "SessionStart keeps status", state: working, event: ev(.sessionStart), status: .working, effect: .none),
        Row(name: "UserPromptSubmit from done -> working", state: done, event: ev(.userPromptSubmit), status: .working, activity: "Thinking…", effect: .resolveAll),
        Row(name: "PreToolUse no pending -> working + activity", state: done, event: ev(.preToolUse, tool: "Bash", input: bash("ls")), status: .working, activity: "$ ls", effect: .sweepLater),
        Row(name: "PreToolUse with pending stays needsYou", state: SessionState(status: .needsYou, activity: "a", lastTs: 5),
            event: ev(.preToolUse, tool: "Bash", input: bash("ls")), pending: true, status: .needsYou, activity: "$ ls", effect: .sweepLater),
        Row(name: "PermissionRequest -> needsYou + create", state: working, event: ev(.permissionRequest, tool: "Bash"), status: .needsYou, effect: .create),
        Row(name: "Notification permission_prompt", state: working, event: ev(.notification(.permissionPrompt)), status: .needsYou, effect: .none),
        Row(name: "Notification elicitation_dialog", state: working, event: ev(.notification(.elicitationDialog)), status: .needsYou, effect: .none),
        Row(name: "Notification agent_needs_input", state: working, event: ev(.notification(.agentNeedsInput)), status: .needsYou, effect: .none),
        Row(name: "Notification idle_prompt from working -> idle", state: working, event: ev(.notification(.idlePrompt)), status: .idle, effect: .none),
        Row(name: "Notification idle_prompt from done stays done", state: done, event: ev(.notification(.idlePrompt)), status: .done, effect: .none),
        Row(name: "PostToolUse -> working + resolve matching", state: SessionState(status: .needsYou, activity: "a", lastTs: 5),
            event: ev(.postToolUse, tool: "Bash", input: bash("ls")), status: .working, effect: .resolveMatching),
        Row(name: "Stop -> done, 80 chars", state: working, event: ev(.stop, msg: String(repeating: "a", count: 81)), status: .done,
            activity: String(repeating: "a", count: 80), effect: .resolveAll),
        Row(name: "subagent PreToolUse -> parent activity only", state: done, event: ev(.preToolUse, agent: "a1", tool: "Bash", input: bash("ls")), status: .done, activity: "$ ls", effect: .none),
        Row(name: "subagent Stop ignored", state: working, event: ev(.stop, agent: "a1", msg: "x"), status: nil, effect: .none),
        Row(name: "subagent PreToolUse unknown parent dropped", state: nil, event: ev(.preToolUse, agent: "a1", tool: "Bash"), status: nil, effect: .none),
        Row(name: "subagent PermissionRequest creates approval on parent", state: working, event: ev(.permissionRequest, agent: "a1", tool: "Bash"), status: .needsYou, effect: .create),
    ]

    @Test(arguments: rows) func testTable(row: Row) {
        let t = StatusMachine.reduce(session: row.state, event: row.event, ts: 10, hasPending: row.pending)
        #expect(t.approval == row.effect)
        if let status = row.status {
            guard case .upsert(let s) = t.change else { Issue.record("expected upsert, got \(t.change)"); return }
            #expect(s.status == status)
            if let a = row.activity { #expect(s.activity == a) }
        } else {
            #expect(t.change == .ignored)
        }
    }

    @Test func testSessionEndRemoves() {
        let t = StatusMachine.reduce(session: Self.working, event: Self.ev(.sessionEnd), ts: 10, hasPending: true)
        #expect(t.change == .remove)
        #expect(t.approval == .resolveAll)
    }
    @Test func testOutOfOrderTsIgnored() {
        let s = SessionState(status: .needsYou, activity: "a", lastTs: 10)
        let t = StatusMachine.reduce(session: s, event: Self.ev(.preToolUse, tool: "Bash", input: bash("ls")), ts: 9, hasPending: true)
        #expect(t.change == .ignored)
        #expect(t.approval == .none)
    }
    @Test func testLatePreToolUseAfterNeedsYou() {
        let s = SessionState(status: .needsYou, activity: "a", lastTs: 10)
        let t = StatusMachine.reduce(session: s, event: Self.ev(.preToolUse, tool: "Bash", input: bash("ls")), ts: 11, hasPending: true)
        guard case .upsert(let n) = t.change else { Issue.record("no upsert"); return }
        #expect(n.status == .needsYou)
    }
    @Test func testSessionEndAppliesDespiteOlderTs() {
        let s = SessionState(status: .working, activity: "a", lastTs: 100)
        #expect(StatusMachine.reduce(session: s, event: Self.ev(.sessionEnd), ts: 1, hasPending: false).change == .remove)
    }
    @Test func testStalePermissionRequestStillCreatesApproval() {
        let s = SessionState(status: .working, activity: "a", lastTs: 100)
        let t = StatusMachine.reduce(session: s, event: Self.ev(.permissionRequest, tool: "Bash"), ts: 50, hasPending: false)
        #expect(t.change == .ignored)
        #expect(t.approval == .create)
    }
}

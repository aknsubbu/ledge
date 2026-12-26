import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeClaude

private func json(_ text: String) -> JSONValue { try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }

private let dateRule = #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"date:*"}],"behavior":"allow","destination":"localSettings"}]"#

@Suite struct ApprovalReviewTests {
    private struct Held {
        let approval: Approval
        let reply: Task<HookReply, Never>
        let shared: ClaudeShared
        let service: ClaudeService
        func decide(_ decision: ClaudeDecision, note: String? = nil) async throws {
            let params = try JSONEncoder().encode(ClaudeDecideParams(approvalId: approval.id, decision: decision, note: note))
            _ = try await service.handle(action: "claude.decide", params: params)
        }
    }

    private func hold(_ tool: String, _ input: JSONValue, suggestions: JSONValue? = nil, agent: AgentKind? = nil) async throws -> Held {
        let shared = ClaudeShared(clock: ManualClock(), logger: LogSpy(), git: FakeGit(),
                                  policy: { ApprovalPolicy(timeoutSec: 50, onTimeout: "fallthrough") })
        let service = ClaudeService(shared: shared)
        await service.start(hub: Hub(paths: try makeTestPaths()))
        let extra: [String: JSONValue] = suggestions.map { ["permission_suggestions": $0] } ?? [:]
        var ingest = hookIngest("PermissionRequest", ts: 100, tool: tool, input: input, extra: extra)
        ingest.agent = agent
        let sent = ingest
        let reply = Task { await service.hook(sent) }
        _ = await waitUntil { await !shared.broker.approvals().isEmpty }
        let approval = try #require(await shared.broker.approvals().first)
        return Held(approval: approval, reply: reply, shared: shared, service: service)
    }

    private func release(_ held: Held) async throws {
        try await held.decide(.deny)
        _ = await held.reply.value
    }

    // MARK: edits are shown as before and after

    @Test func editIsBeforeAndAfterNotRawInput() async throws {
        let h = try await hold("Edit", json(#"{"file_path":"/p/a.swift","old_string":"let a = 1\nlet b = 2","new_string":"let a = 1\nlet b = 3","replace_all":false}"#))
        #expect(h.approval.changes == [ApprovalChange(before: "let a = 1\nlet b = 2", after: "let a = 1\nlet b = 3")])
        let detail = try #require(h.approval.detail)
        #expect(detail.hasPrefix("Edit /p/a.swift"))
        #expect(!detail.contains("old_string") && !detail.contains("new_string") && !detail.contains("replace_all"))
        try await release(h)
    }

    @Test func replaceAllIsMarkedOnTheChange() async throws {
        let h = try await hold("Edit", json(#"{"file_path":"/p/a","old_string":"x","new_string":"y","replace_all":true}"#))
        #expect(h.approval.changes == [ApprovalChange(before: "x", after: "y", everyMatch: true)])
        try await release(h)
    }

    @Test func multiEditListsEveryEditInOrder() async throws {
        let h = try await hold("MultiEdit", json(#"{"file_path":"/p/a","edits":[{"old_string":"one","new_string":"1"},{"old_string":"two","new_string":"2","replace_all":true}]}"#))
        #expect(h.approval.changes == [ApprovalChange(before: "one", after: "1"), ApprovalChange(before: "two", after: "2", everyMatch: true)])
        #expect(h.approval.detail?.contains("old_string") == false)
        try await release(h)
    }

    @Test func writeShowsTheWholeContentAsAfter() async throws {
        let h = try await hold("Write", json(#"{"file_path":"/p/new.txt","content":"hello\nworld"}"#))
        #expect(h.approval.changes == [ApprovalChange(before: "", after: "hello\nworld")])
        #expect(h.approval.detail?.hasPrefix("Write /p/new.txt") == true)
        #expect(h.approval.detail?.contains("hello") == false)
        try await release(h)
    }

    @Test func notebookEditKeepsTheFieldsThatAreNotTheSource() async throws {
        let h = try await hold("NotebookEdit", json(#"{"notebook_path":"/p/n.ipynb","cell_id":"c-77","new_source":"x = 2","edit_mode":"replace"}"#))
        #expect(h.approval.changes == [ApprovalChange(before: "", after: "x = 2")])
        let detail = try #require(h.approval.detail)
        #expect(detail.contains("cell_id") && detail.contains("c-77") && detail.contains("edit_mode"))
        #expect(!detail.contains("new_source"))
        try await release(h)
    }

    @Test func aFieldNobodyExpectedStaysVisible() async throws {
        let h = try await hold("Edit", json(#"{"file_path":"/p/a","old_string":"x","new_string":"y","surprise":"rm -rf"}"#))
        #expect(h.approval.changes == [ApprovalChange(before: "x", after: "y")])
        #expect(h.approval.detail?.contains("surprise") == true && h.approval.detail?.contains("rm -rf") == true)
        try await release(h)
    }

    @Test(arguments: [
        ("Edit", #"{"file_path":"/p/a","new_string":"kept-visible"}"#),
        ("Edit", #"{"file_path":"/p/a","old_string":7,"new_string":"kept-visible"}"#),
        ("Edit", #"{"file_path":"/p/a","old_string":"x","new_string":"kept-visible","replace_all":"yes"}"#),
        ("MultiEdit", #"{"file_path":"/p/a","edits":[{"old_string":"x","new_string":"kept-visible","extra":1}]}"#),
        ("MultiEdit", #"{"file_path":"/p/a","edits":[{"old_string":"x","new_string":"kept-visible"},"odd"]}"#),
        ("Write", #"{"file_path":"/p/a","content":["kept-visible"]}"#),
    ])
    func anUnexpectedShapeIsShownRaw(_ tool: String, _ input: String) async throws {
        let h = try await hold(tool, json(input))
        #expect(h.approval.changes == nil)
        #expect(h.approval.detail?.contains("kept-visible") == true)
        try await release(h)
    }

    @Test func hiddenCharactersAreReplacedAndAnnounced() async throws {
        let h = try await hold("Edit", .object(["file_path": .string("/p/a"), "old_string": .string("a\u{200B}b"), "new_string": .string("a\u{2060}b")]))
        #expect(h.approval.changes == [ApprovalChange(before: "a\u{FFFD}b", after: "a\u{FFFD}b")])
        #expect(h.approval.detail?.contains("unprintable") == true)
        try await release(h)
    }

    @Test func aLongSideIsCutAndSaysSo() async throws {
        let h = try await hold("Write", .object(["file_path": .string("/p/a"), "content": .string(String(repeating: "x", count: 9000) + "THE-END")]))
        let after = try #require(h.approval.changes?.first?.after)
        #expect(after.count > 3000 && after.count < 4200)
        #expect(after.contains("TRUNCATED") && !after.contains("THE-END"))
        #expect(h.approval.detail?.contains("TRUNCATED") == true)
        try await release(h)
    }

    @Test func moreThanTwentyEditsSaySo() async throws {
        let edits: [JSONValue] = (1...25).map { .object(["old_string": .string("a\($0)"), "new_string": .string("b\($0)")]) }
        let h = try await hold("MultiEdit", .object(["file_path": .string("/p/a"), "edits": .array(edits)]))
        #expect(h.approval.changes?.count == 20)
        #expect(h.approval.detail?.contains("TRUNCATED") == true)
        try await release(h)
    }

    // MARK: a command is shown once, with Claude's description apart from it

    @Test func bashDescriptionBecomesANote() async throws {
        let h = try await hold("Bash", json(#"{"command":"ls","description":"List files"}"#))
        #expect(h.approval.note == "List files")
        #expect(h.approval.detail == "ls")
        #expect(h.approval.summary == "$ ls")
        #expect(h.approval.changes == nil)
        try await release(h)
    }

    @Test func bashDescriptionThatIsNotTextStaysVisible() async throws {
        let h = try await hold("Bash", json(#"{"command":"ls","description":{"odd":1}}"#))
        #expect(h.approval.note == nil)
        #expect(h.approval.detail?.contains("description") == true)
        try await release(h)
    }

    @Test func noteIsOneShortSanitisedLine() async throws {
        let text = "a\nb\u{202E}c " + String(repeating: "d", count: 900)
        let h = try await hold("Bash", .object(["command": .string("ls"), "description": .string(text)]))
        let note = try #require(h.approval.note)
        #expect(!note.contains("\n") && !note.unicodeScalars.contains("\u{202E}"))
        #expect(note.count <= 300 && note.hasPrefix("a b"))
        try await release(h)
    }

    // MARK: allow for this session

    @Test func allowForSessionSendsClaudesRuleForTheSessionOnly() async throws {
        let h = try await hold("Bash", bash("date"), suggestions: json(dateRule))
        #expect(h.approval.sessionScope == ["Bash(date:*)"])
        try await h.decide(.allowSession)
        let rule = json(#"{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"date:*"}],"behavior":"allow","destination":"session"}"#)
        #expect(await h.reply.value == HookReply(decision: .allow, updatedPermissions: [rule]))
        #expect(await h.shared.broker.approvals().first?.state == .allowed)
    }

    @Test func allowOnceSendsNoRule() async throws {
        let h = try await hold("Bash", bash("date"), suggestions: json(dateRule))
        try await h.decide(.allow)
        #expect(await h.reply.value == HookReply(decision: .allow))
    }

    @Test(arguments: [
        (#"[{"type":"setMode","mode":"acceptEdits","destination":"session"}]"#, ["all file edits (also rm, rmdir, mv, cp, sed, mkdir, touch)"]),
        (#"[{"type":"addDirectories","directories":["/tmp/x","/tmp/y"],"destination":"session"}]"#, ["access to /tmp/x", "access to /tmp/y"]),
        (#"[{"type":"addRules","rules":[{"toolName":"WebSearch"}],"behavior":"allow","destination":"localSettings"}]"#, ["every WebSearch call"]),
        (#"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"npm test:*"},{"toolName":"Bash","ruleContent":"npm run:*"}],"behavior":"allow","destination":"userSettings"},{"type":"setMode","mode":"acceptEdits","destination":"session"}]"#,
         ["Bash(npm test:*)", "Bash(npm run:*)", "all file edits (also rm, rmdir, mv, cp, sed, mkdir, touch)"]),
    ])
    func theScopeIsSpelledOut(_ suggestions: String, _ lines: [String]) async throws {
        let h = try await hold("Bash", bash("date"), suggestions: json(suggestions))
        #expect(h.approval.sessionScope == lines)
        try await h.decide(.allowSession)
        let sent = try #require(await h.reply.value.updatedPermissions)
        #expect(sent.count == json(suggestions).arrayValue?.count)
        #expect(sent.allSatisfy { $0["destination"]?.stringValue == "session" })
    }

    @Test(arguments: [
        "[]", "{}", #""addRules""#,
        #"[{"type":"setMode","mode":"bypassPermissions","destination":"session"}]"#,
        #"[{"type":"setMode","mode":"auto","destination":"session"}]"#,
        #"[{"type":"setMode","mode":"dontAsk","destination":"session"}]"#,
        #"[{"type":"setMode","mode":"plan","destination":"session"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":"Bash"}],"behavior":"deny","destination":"session"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":"Bash"}],"behavior":"ask","destination":"session"}]"#,
        #"[{"type":"replaceRules","rules":[{"toolName":"Bash"}],"behavior":"allow","destination":"session"}]"#,
        #"[{"type":"removeRules","rules":[{"toolName":"Bash"}],"behavior":"allow","destination":"session"}]"#,
        #"[{"type":"somethingNew","destination":"session"}]"#,
        #"[{"type":"setMode","mode":"acceptEdits","destination":"session"},{"type":"setMode","mode":"bypassPermissions","destination":"session"}]"#,
        #"[{"type":"addRules","rules":[],"behavior":"allow"}]"#,
        #"[{"type":"addRules","behavior":"allow"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":""}],"behavior":"allow"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":1}],"behavior":"allow"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":""}],"behavior":"allow"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":5}],"behavior":"allow"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"ls","surprise":true}],"behavior":"allow"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"ls"}],"behavior":"allow","surprise":true}]"#,
        #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"ls\nrm"}],"behavior":"allow"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"ls\u202Erm"}],"behavior":"allow"}]"#,
        #"[{"type":"addDirectories","directories":[]}]"#,
        #"[{"type":"addDirectories","directories":[1]}]"#,
    ])
    func anythingElseIsNotOffered(_ suggestions: String) async throws {
        let h = try await hold("Bash", bash("date"), suggestions: json(suggestions))
        #expect(h.approval.sessionScope == nil)
        await #expect(throws: LedgeError.self) { try await h.decide(.allowSession) }
        #expect(await h.shared.broker.approvals().first?.state == .pending)
        try await release(h)
    }

    @Test(arguments: [(1, 400), (11, 3)])
    func aScopeTooBigToReadIsNotOffered(_ rules: Int, _ length: Int) async throws {
        let list: [JSONValue] = (0..<rules).map { .object(["toolName": .string("Bash"), "ruleContent": .string(String(repeating: "a", count: length) + "\($0)")]) }
        let entry = JSONValue.object(["type": .string("addRules"), "rules": .array(list), "behavior": .string("allow")])
        let h = try await hold("Bash", bash("date"), suggestions: .array([entry]))
        #expect(h.approval.sessionScope == nil)
        try await release(h)
    }

    @Test func nothingSuggestedMeansNothingOffered() async throws {
        let h = try await hold("Bash", bash("date"))
        #expect(h.approval.sessionScope == nil)
        await #expect(throws: LedgeError.self) { try await h.decide(.allowSession) }
        try await release(h)
    }

    @Test func codexIsNeverOffered() async throws {
        let h = try await hold("Bash", bash("date"), suggestions: json(dateRule), agent: .codex)
        #expect(h.approval.sessionScope == nil)
        try await release(h)
    }

    // MARK: deny with a note

    @Test func aNoteIsWhatClaudeIsTold() async throws {
        let h = try await hold("Bash", bash("npm install"))
        try await h.decide(.deny, note: "  use pnpm instead \n")
        #expect(await h.reply.value == HookReply(decision: .deny, message: "Denied from Ledge: use pnpm instead"))
    }

    @Test(arguments: [nil, "", "  \n "] as [String?])
    func noNoteLeavesTheUsualMessage(_ note: String?) async throws {
        let h = try await hold("Bash", bash("date"))
        try await h.decide(.deny, note: note)
        #expect(await h.reply.value == HookReply(decision: .deny))
    }

    @Test func hiddenCharactersInANoteAreReplaced() async throws {
        let h = try await hold("Bash", bash("date"))
        try await h.decide(.deny, note: "a\u{202E}b")
        #expect(await h.reply.value.message == "Denied from Ledge: a\u{FFFD}b")
    }

    @Test(arguments: [(ClaudeDecision.allow, "ok"), (.allowSession, "ok"), (.deny, String(repeating: "a", count: 501))])
    func aNoteThatCannotBeSentDecidesNothing(_ decision: ClaudeDecision, _ note: String) async throws {
        let h = try await hold("Bash", bash("date"))
        await #expect(throws: LedgeError.self) { try await h.decide(decision, note: note) }
        #expect(await h.shared.broker.approvals().first?.state == .pending)
        try await release(h)
    }
}

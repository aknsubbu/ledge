import Foundation
import Testing
@testable import LedgeProto

struct HookTests {
    @Test func testHookPayloadIsOpaque() throws {
        let src = #"{"v":1,"event":"PreToolUse","payload":{"session_id":"s","hook_event_name":"PreToolUse","brand_new_field":{"x":[1,2,{"y":null}]},"tool_input":{"command":"ls"}},"ts":99}"#
        let ing = try JSONDecoder().decode(HookIngest.self, from: Data(src.utf8))
        #expect(ing.payload["brand_new_field"] != nil)
        let out = try JSONEncoder().encode(ing)
        #expect(try canonicalJSON(out) == canonicalJSON(Data(src.utf8)))
    }

    @Test func testReplyDecisionRawValues() throws {
        for (raw, d) in [("allow", HookReply.Decision.allow), ("deny", .deny), ("none", .none)] {
            let r = try JSONDecoder().decode(HookReply.self, from: Data(#"{"decision":"\#(raw)"}"#.utf8))
            #expect(r.decision == d)
        }
    }

    @Test func testNotificationTypeKnownAndUnknown() throws {
        #expect(NotificationType(rawValue: "permission_prompt") == .permissionPrompt)
        #expect(NotificationType(rawValue: "idle_prompt") == .idlePrompt)
        #expect(NotificationType(rawValue: "elicitation_dialog") == .elicitationDialog)
        #expect(NotificationType(rawValue: "agent_needs_input") == .agentNeedsInput)
        #expect(NotificationType(rawValue: "some_future_type") == .unknown)
        let wrap = try JSONDecoder().decode([String: NotificationType].self, from: Data(#"{"t":"some_future_type"}"#.utf8))
        #expect(wrap["t"] == .unknown)
    }

    @Test func testIngestNotificationTypeAccessor() throws {
        let src = #"{"v":1,"event":"Notification","payload":{"session_id":"s","hook_event_name":"Notification","notification_type":"agent_needs_input"},"ts":1}"#
        let ing = try JSONDecoder().decode(HookIngest.self, from: Data(src.utf8))
        #expect(ing.notificationType == .agentNeedsInput)
        let src2 = src.replacingOccurrences(of: "agent_needs_input", with: "brand_new")
        #expect(try JSONDecoder().decode(HookIngest.self, from: Data(src2.utf8)).notificationType == .unknown)
    }

    @Test func testUnknownTerminalDecodesToUnknown() throws {
        #expect(try JSONDecoder().decode([String: TerminalKind].self, from: Data(#"{"t":"warp"}"#.utf8))["t"] == .unknown)
        #expect(try JSONDecoder().decode([String: TerminalKind].self, from: Data(#"{"t":"iterm"}"#.utf8))["t"] == .iterm)
        let s = #"{"id":"s1","terminal":"warp","canInject":false,"cwd":"/a","project":"a","startedAt":1,"lastEventAt":1,"status":"idle","activity":""}"#
        let sess = try JSONDecoder().decode(Session.self, from: Data(s.utf8))
        #expect(sess.terminal == .unknown)
    }

    @Test func testRealCaptureCorrelationKeys() throws {
        func load(_ n: String) throws -> HookIngest {
            try JSONDecoder().decode(HookIngest.self, from: Data(contentsOf: FixtureLoader.fixtures.appendingPathComponent("hooks/\(n).json")))
        }
        let pre = try load("PreToolUse"), perm = try load("PermissionRequest")
        #expect(pre.payload["tool_use_id"] != nil)
        #expect(perm.payload["tool_use_id"] == nil)   // S1: PermissionRequest carries no tool_use_id
        for k in ["session_id", "prompt_id", "tool_name", "tool_input"] { #expect(pre.payload[k] == perm.payload[k], "\(k)") }
        #expect(try load("Notification").notificationType == .permissionPrompt)
    }
}

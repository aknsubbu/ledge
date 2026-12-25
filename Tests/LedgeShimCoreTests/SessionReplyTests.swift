import Foundation
import LedgeProto
import Testing
@testable import LedgeShimCore

@Suite(.serialized) struct SessionReplyTests {
    static let rules = #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"date:*"}],"behavior":"allow","destination":"session"}]"#
    static let allowWithRules = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow","updatedPermissions":\#(rules)}}}"#

    private func out(_ body: String) -> String? {
        HookReplyParser.stdout(forReplyBody: Array(body.utf8)).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func allowCarriesTheRulesOn() {
        #expect(out(#"{"decision":"allow","updatedPermissions":\#(Self.rules)}"#) == Self.allowWithRules)
        #expect(out(#"{"updatedPermissions" : \#(Self.rules) , "decision":"allow"}"#) == Self.allowWithRules)
    }

    @Test(arguments: [#"[{"a":}]"#, "[1]", "[]", #"{"type":"setMode"}"#, #""x""#, "null", #"[{"a":1},]"#])
    func unusableRulesFallBackToAllowOnce(_ bad: String) {
        #expect(out(#"{"decision":"allow","updatedPermissions":\#(bad)}"#) == HookReplyParserTests.allow)
    }

    @Test func rulesNestedDeeperAreIgnored() {
        #expect(out(#"{"x":{"updatedPermissions":\#(Self.rules)},"decision":"allow"}"#) == HookReplyParserTests.allow)
    }

    @Test func denyNeverCarriesRules() {
        #expect(out(#"{"decision":"deny","updatedPermissions":\#(Self.rules)}"#) == HookReplyParserTests.deny("Denied from Ledge"))
    }

    private func binary(_ args: [String], stdin: Data) throws -> String {
        var output = ""
        try HookBinaryTests().withServer(.reply(status: 200, body: #"{"decision":"allow","updatedPermissions":\#(Self.rules)}"#, delay: 0)) { _, dir in
            let result = try ShimProcess.run("ledge-hook", args: args, env: ShimProcess.env(home: dir), stdin: stdin)
            output = String(decoding: result.stdout, as: UTF8.self)
        }
        return output
    }

    @Test func claudeGetsTheRules() throws {
        #expect(try binary(["PermissionRequest"], stdin: Data(#"{"session_id":"x"}"#.utf8)) == Self.allowWithRules)
    }

    @Test func codexNeverGetsTheRules() throws {
        #expect(try binary(["PermissionRequest", "--agent", "codex", "--wait", "2"], stdin: AgentHookBinaryTests.grok()) == HookBinaryTests.allowJSON)
    }
}

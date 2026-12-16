import Foundation
import LedgeProto
import Testing

@Suite struct AgentContractTests {
    @Test func installPreviewDecodesOptionalAgent() throws {
        let decoder = JSONDecoder()
        let grok = try decoder.decode(ClaudeInstallPreviewParams.self, from: Data(#"{"agent":"grok"}"#.utf8))
        #expect(grok.agent == .grok)

        let legacy = try decoder.decode(ClaudeInstallPreviewParams.self, from: Data("{}".utf8))
        #expect(legacy.agent == nil)
    }

    @Test func agentIsOptionalAndMissingMeansClaude() throws {
        let a = try JSONDecoder().decode(Approval.self, from: Data(#"{"id":"1","sessionId":"s","tool":"Bash","summary":"$ ls","cwd":"/","createdAt":1,"deadlineAt":2,"state":"pending"}"#.utf8))
        #expect(a.agent == nil)
    }

    @Test func perAgentUsageDecodes() throws {
        let u = try JSONDecoder().decode(UsageSlice.self, from: Data(#"{"source":"none","agents":[{"agent":"grok","windows":[{"label":"Plan","usedPct":51}],"asOf":7},{"agent":"codex","windows":[]}]}"#.utf8))
        #expect(u.agents?.map(\.agent) == [.grok, .codex])
        #expect(u.agents?[1].asOf == nil)
    }
}

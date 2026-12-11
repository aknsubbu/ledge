import Foundation
import LedgeProto

public struct GrokUsage: AgentUsageReading {
    public let agent: AgentKind = .grok
    public let executable: String
    public let timeout: TimeInterval

    public init(executable: String, timeout: TimeInterval = 25) {
        self.executable = executable
        self.timeout = timeout
    }

    public func read() async throws -> [AgentUsageWindow] {
        let output = try await AgentStdioSession.run(
            executable: executable,
            arguments: ["usage", "--json"],
            timeout: timeout
        ) { session in
            let data = await collectStdout(from: session)
            if data.isEmpty {
                throw session.failureDetail("grok exited without output")
            }
            return data
        }
        return try Self.parse(output)
    }

    public static func parse(_ output: Data) throws -> [AgentUsageWindow] {
        let root: JSONValue
        do {
            root = try JSONDecoder().decode(JSONValue.self, from: output)
        } catch {
            throw AgentUsageError.failed("invalid JSON from Grok: \(error.localizedDescription)")
        }
        guard root["status"]?.stringValue == "ok" else {
            throw AgentUsageError.failed("grok usage status is not ok")
        }
        guard let rawUsed = root["usedPercent"]?.doubleValue else {
            throw AgentUsageError.failed("missing usedPercent in Grok response")
        }
        guard let used = clampUsedPct(rawUsed) else {
            throw AgentUsageError.failed("invalid usedPercent in Grok response")
        }
        let resetsAt = root["resetsAt"]?.stringValue.flatMap(parseAgentISO8601)
        return [AgentUsageWindow(label: "Plan", usedPct: used, resetsAt: resetsAt)]
    }
}

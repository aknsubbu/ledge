import Foundation
import LedgeProto

struct AgentRequest: Sendable, Equatable {
    let agent: AgentKind
    let sessionId, tool, summary: String
    let detail: String?
    let cwd: String

    init(_ ingest: HookIngest, agent: AgentKind) {
        self.agent = agent
        let payload = ingest.payload
        cwd = payload["cwd"]?.stringValue ?? ""
        let name: String?
        let input: JSONValue?
        switch agent {
        case .codex, .claude:
            sessionId = payload["session_id"]?.stringValue ?? ""
            name = payload["tool_name"]?.stringValue
            input = payload["tool_input"]
        case .copilot:
            sessionId = payload["sessionId"]?.stringValue ?? payload["session_id"]?.stringValue ?? ""
            name = payload["toolName"]?.stringValue ?? payload["tool_name"]?.stringValue
            input = payload["toolArgs"] ?? payload["toolInput"] ?? payload["tool_input"]
        case .antigravity:
            sessionId = payload["conversationId"]?.stringValue ?? ""
            name = payload["toolCall"]?["name"]?.stringValue
            input = payload["toolCall"]?["args"]
        case .grok:
            sessionId = payload["session_id"]?.stringValue ?? payload["sessionId"]?.stringValue ?? ""
            name = payload["tool_name"]?.stringValue ?? payload["toolName"]?.stringValue
            input = payload["tool_input"] ?? payload["toolInput"]
        }

        let toolName = name ?? ""
        let hasTool = !toolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        tool = hasTool ? Self.escapeBidiControls(toolName) : "Tool"
        let args: JSONValue?
        if hasTool, agent == .copilot, let raw = input?.stringValue,
           let parsed = try? JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8)) {
            args = parsed
            // Show the original argument text, number spellings included. With a repeated key we cannot tell what
            // would run, so there is nothing safe to show: no detail means no approval is offered.
            detail = Self.hasRepeatedKey(raw) ? nil : Self.escapeBidiControls(raw)
        } else {
            args = input
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let shown = hasTool ? (input ?? payload) : payload
            detail = (try? encoder.encode(shown)).map { Self.escapeBidiControls(String(decoding: $0, as: UTF8.self)) }
        }
        switch tool {
        case "Bash", "bash", "run_command", "run_terminal_command", "run_terminal_cmd":
            // Only the field this agent runs: an extra look-alike field must not become the summary.
            let command = args?[agent == .antigravity ? "CommandLine" : "command"]?.stringValue
            summary = command.map { "$ " + Self.escapeBidiControls($0) } ?? tool
        default:
            summary = tool
        }
    }

    /// JSON parsers disagree on which copy of a repeated key wins. `json` must already be valid JSON.
    private static func hasRepeatedKey(_ json: String) -> Bool {
        let bytes = Array(json.utf8)
        var open: [Set<String>] = []   // keys seen in each enclosing object or array
        var i = 0
        while i < bytes.count {
            switch bytes[i] {
            case UInt8(ascii: "{"), UInt8(ascii: "["): open.append([])
            case UInt8(ascii: "}"), UInt8(ascii: "]"): _ = open.popLast()
            case UInt8(ascii: "\""):
                var end = i + 1
                while end < bytes.count, bytes[end] != UInt8(ascii: "\"") { end += bytes[end] == UInt8(ascii: "\\") ? 2 : 1 }
                guard end < bytes.count else { return true }
                var next = end + 1
                while next < bytes.count, [9, 10, 13, 32].contains(bytes[next]) { next += 1 }
                // A string followed by a colon is a key. Compare it decoded, so escapes cannot disguise a repeat.
                if next < bytes.count, bytes[next] == UInt8(ascii: ":"), !open.isEmpty {
                    guard let key = try? JSONDecoder().decode(String.self, from: Data(bytes[i...end])),
                          open[open.count - 1].insert(key).inserted else { return true }
                }
                i = end
            default: break
            }
            i += 1
        }
        return false
    }

    private static func escapeBidiControls(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0.properties.isBidiControl }) else { return text }
        var result = ""
        for scalar in text.unicodeScalars {
            if scalar.properties.isBidiControl {
                result += String(format: "\\u%04X", scalar.value)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}

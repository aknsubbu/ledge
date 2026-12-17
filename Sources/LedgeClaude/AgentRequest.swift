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
        let rawCwd = payload["cwd"]?.stringValue ?? ""
        cwd = ToolSummarizer.sanitize(rawCwd)
        let name: String?
        let input: JSONValue?
        let ambiguousInput: Bool
        switch agent {
        case .codex, .claude:
            sessionId = payload["session_id"]?.stringValue ?? ""
            name = payload["tool_name"]?.stringValue
            (input, ambiguousInput) = Self.resolveInput(in: payload, keys: ["tool_input"])
        case .copilot:
            sessionId = payload["sessionId"]?.stringValue ?? payload["session_id"]?.stringValue ?? ""
            name = Self.resolveToolName(in: payload)
            (input, ambiguousInput) = Self.resolveInput(in: payload, keys: ["toolArgs", "toolInput", "tool_input"])
        case .antigravity:
            sessionId = payload["conversationId"]?.stringValue ?? ""
            name = payload["toolCall"]?["name"]?.stringValue
            input = payload["toolCall"]?["args"]
            ambiguousInput = false
        case .grok:
            sessionId = payload["session_id"]?.stringValue ?? payload["sessionId"]?.stringValue ?? ""
            name = Self.resolveToolName(in: payload)
            (input, ambiguousInput) = Self.resolveInput(in: payload, keys: ["tool_input", "toolInput"])
        }

        let toolName = name ?? ""
        let hasTool = !toolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        tool = hasTool ? ToolSummarizer.sanitize(toolName) : "Tool"
        let args: JSONValue?
        var detail: String?
        if hasTool, !ambiguousInput, agent == .copilot, let raw = input?.stringValue,
           let parsed = try? JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8)) {
            args = parsed
            // Show the original argument text, number spellings included. With a repeated key we cannot tell what
            // would run, so there is nothing safe to show: no detail means no approval is offered.
            detail = hasRepeatedJSONKey(raw) ? nil : ToolSummarizer.sanitize(raw)
        } else {
            args = ambiguousInput ? nil : input
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let shown = (hasTool && !ambiguousInput) ? (input ?? payload) : payload
            detail = (try? encoder.encode(shown)).map { ToolSummarizer.sanitize(String(decoding: $0, as: UTF8.self)) }
        }
        switch tool {
        case "Bash", "bash", "run_command", "run_terminal_command", "run_terminal_cmd":
            // Only the field this agent runs: an extra look-alike field must not become the summary.
            let command = args?[agent == .antigravity ? "CommandLine" : "command"]?.stringValue
            summary = command.map { "$ " + ToolSummarizer.sanitize($0) } ?? tool
        case let name where Self.fileTools.contains(name.lowercased()):
            // Name what will really be written, ahead of the content, as the Claude dialog does.
            let found = Self.targets(tool: name.lowercased(), args: args)
            // Which key an agent really uses is its business, so with several we show all and say how many.
            let count = found.paths.count > 1 ? "\(found.paths.count) paths · " : ""
            summary = found.paths.first.map {
                count + ToolSummarizer.clipKeepingTail(Self.oneLine("\(name) \(ToolSummarizer.standardize($0, cwd: rawCwd))"))
            } ?? name
            var lines: [String] = []
            for raw in found.paths {
                let target = ToolSummarizer.standardize(raw, cwd: rawCwd)
                lines.append(Self.oneLine("\(name) \(target)"))
                for real in ToolSummarizer.destinations(of: raw, cwd: rawCwd, shown: target) {
                    lines.append(Self.oneLine("⚠ resolves via symlink to \(real)"))
                }
            }
            if found.paths.isEmpty { lines = ["⚠ target path not identified: read the input below"] }
            if found.incomplete { lines.insert("⚠ the target list may be incomplete: read the input below", at: 0) }
            // No detail means no approval is offered; a header must not turn that into an approvable request.
            detail = detail.map { lines.joined(separator: "\n") + "\n\n" + $0 }
        default:
            summary = tool
        }
        self.detail = detail
    }

    private static let fileTools: Set<String> = [
        "edit", "create", "write", "multiedit", "apply_patch", "str_replace_editor", "search_replace", "write_to_file",
        "replace_file_content", "multi_replace_file_content", "edit_file", "code_action", "file_change",
    ]
    private static let pathKeys: Set<String> = ["path", "filepath", "targetfile", "absolutepath", "notebookpath", "filename"]
    private static let patchMarkers = ["*** Add File: ", "*** Update File: ", "*** Delete File: ", "*** Move to: "]
    private static let patchFraming: Set<String> = ["*** Begin Patch", "*** End Patch", "*** End of File"]
    private static func disguises(_ u: Unicode.Scalar) -> Bool {
        switch u.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: return true
        default: return false
        }
    }

    /// Every path a file tool names: under a path-like key and, for `apply_patch`, in the patch headers. Patch-like
    /// lines in another tool's file content are content, and must not be shown as targets. `incomplete` = a patch
    /// header this does not understand.
    private static func targets(tool: String, args: JSONValue?) -> (paths: [String], incomplete: Bool) {
        var found: [String] = []
        var incomplete = false
        func add(_ path: String) { if !path.isEmpty, !found.contains(path) { found.append(path) } }
        func header(_ raw: Substring) {
            // Look past anything a consumer might trim, and say so when it is more than plain spaces.
            let lead = raw.unicodeScalars.drop {
                $0.properties.isWhitespace || $0.properties.isDefaultIgnorableCodePoint || disguises($0)
            }
            guard lead.starts(with: "***".unicodeScalars) else { return }
            let line = String(Substring(lead)).trimmingCharacters(in: .whitespaces)
            if line.unicodeScalars.count != raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t")).unicodeScalars.count { incomplete = true }
            if let marker = patchMarkers.first(where: line.hasPrefix) {
                let path = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
                // A separator or format character in a path can make it read as something else.
                if path.unicodeScalars.contains(where: disguises) { incomplete = true }
                add(path)
            } else if !patchFraming.contains(line) {
                incomplete = true
            }
        }
        func walk(_ value: JSONValue, key: String) {
            switch value {
            case .object(let fields):
                for (k, v) in fields.sorted(by: { $0.key < $1.key }) { walk(v, key: k) }
            case .array(let items):
                for item in items { walk(item, key: key) }
            case .string(let s):
                if pathKeys.contains(key.lowercased().replacingOccurrences(of: "_", with: "")) { add(s) }
                // Lines end at LF only, as the tool applying the patch reads them.
                if tool == "apply_patch" {
                    for var line in s.unicodeScalars.split(separator: "\n") {
                        if line.last == "\r" { line = line.dropLast() }
                        header(Substring(line))
                    }
                }
            default:
                break
            }
        }
        if let args { walk(args, key: "") }
        return (found, incomplete)
    }

    /// Sanitised, and unable to start a new line of its own in the dialog.
    private static func oneLine(_ text: String) -> String {
        ToolSummarizer.sanitize(text).replacingOccurrences(of: "\n", with: "\u{FFFD}")
    }

    private static func resolveToolName(in payload: JSONValue) -> String? {
        let present = ["tool_name", "toolName"].compactMap { payload[$0] }
        guard let first = present.first?.stringValue,
              present.dropFirst().allSatisfy({ $0.stringValue == first }) else {
            return nil
        }
        return first
    }

    private static func resolveInput(in payload: JSONValue, keys: [String]) -> (input: JSONValue?, ambiguous: Bool) {
        let values = keys.compactMap { key -> JSONValue? in
            guard let v = payload[key], !v.isNull else { return nil }
            return v
        }
        guard let first = values.first else { return (nil, false) }
        if values.dropFirst().contains(where: { $0 != first }) {
            return (nil, true)
        }
        return (first, false)
    }

}

/// JSON parsers disagree on which copy of a repeated key wins. `json` must already be valid JSON.
func hasRepeatedJSONKey(_ json: String) -> Bool {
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

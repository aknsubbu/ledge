import LedgeProto

struct SessionOffer {
    private(set) var lines: [String] = []
    private(set) var updates: [JSONValue] = []

    init?(_ suggestions: JSONValue?) {
        guard let entries = suggestions?.arrayValue, (1...10).contains(entries.count) else { return nil }
        for entry in entries {
            guard var fields = entry.objectValue else { return nil }
            if let destination = fields.removeValue(forKey: "destination"), !Self.readable(destination.stringValue) { return nil }
            guard let scope = Self.scope(fields), lines.count + scope.count <= 10,
                  scope.allSatisfy({ $0.count <= 300 && Self.readable($0) }) else { return nil }
            lines += scope
            fields["destination"] = .string("session")
            updates.append(.object(fields))
        }
    }

    private static func readable(_ value: String?) -> Bool {
        guard let value else { return false }
        return !value.contains("\n") && !value.contains("\t") && ToolSummarizer.sanitize(value) == value
    }

    private static func scope(_ fields: [String: JSONValue]) -> [String]? {
        switch fields["type"]?.stringValue {
        case "setMode":
            guard fields.count == 2, fields["mode"] == .string("acceptEdits") else { return nil }
            // Claude Code's acceptEdits mode also runs these commands without asking.
            return ["all file edits (also rm, rmdir, mv, cp, sed, mkdir, touch)"]
        case "addDirectories":
            guard fields.count == 2, let paths = fields["directories"]?.arrayValue,
                  (1...10).contains(paths.count) else { return nil }
            var lines: [String] = []
            for path in paths {
                guard let name = path.stringValue, !name.isEmpty else { return nil }
                lines.append("access to \(name)")
            }
            return lines
        case "addRules":
            guard fields.count == 3, fields["behavior"] == .string("allow"),
                  let rules = fields["rules"]?.arrayValue, (1...10).contains(rules.count) else { return nil }
            var lines: [String] = []
            for rule in rules {
                guard let name = rule["toolName"]?.stringValue, !name.isEmpty else { return nil }
                if let content = rule["ruleContent"] {
                    // An empty rule may match every call, which "Tool()" would not say.
                    guard rule.objectValue?.count == 2, let text = content.stringValue, !text.isEmpty else { return nil }
                    lines.append("\(name)(\(text))")
                } else {
                    guard rule.objectValue?.count == 1 else { return nil }
                    lines.append("every \(name) call")
                }
            }
            return lines
        default: return nil
        }
    }
}

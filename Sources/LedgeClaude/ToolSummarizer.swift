import Foundation
import LedgeProto

enum ToolSummarizer {
    static let summaryLimit = 160
    static let detailLimit = 2000

    /// One-line description of a tool call for cards and the approval dialog. Never logged (it contains the command).
    static func summarize(tool: String, input: JSONValue?, cwd: String) -> (summary: String, detail: String?) {
        func str(_ key: String) -> String? { input?[key]?.stringValue }
        switch tool {
        case "Bash":
            guard let command = str("command") else { return (tool, nil) }
            return (clip("$ " + collapse(command)), String(command.prefix(detailLimit)))
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "Read":
            guard let path = str("file_path") ?? str("notebook_path") else { return (tool, nil) }
            return (clip("\(tool) \(relative(path, to: cwd))"), nil)
        case "Grep", "Glob":
            guard let pattern = str("pattern") else { return (tool, nil) }
            return (clip("\(tool) \(collapse(pattern))"), nil)
        default:
            return (clip(tool), nil)
        }
    }

    private static func collapse(_ s: String) -> String { s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }

    private static func clip(_ s: String) -> String {
        s.count <= summaryLimit ? s : String(s.prefix(summaryLimit - 1)) + "…"
    }

    private static func relative(_ path: String, to cwd: String) -> String {
        let base = cwd.hasSuffix("/") ? cwd : cwd + "/"
        return !cwd.isEmpty && path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
    }
}

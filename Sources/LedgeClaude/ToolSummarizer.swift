import Foundation
import LedgeProto

enum ToolSummarizer {
    static let summaryLimit = 160
    static let detailLimit = 2000

    /// One-line description of a tool call for cards and the approval dialog. Never logged (it contains the command).
    /// The approval dialog is a security boundary: `detail` must show everything the user is agreeing to,
    /// or say plainly that it does not.
    static func summarize(tool: String, input: JSONValue?, cwd: String) -> (summary: String, detail: String?) {
        func str(_ key: String) -> String? { input?[key]?.stringValue }
        switch tool {
        case "Bash":
            guard let command = str("command") else { return (tool, nil) }
            return (clip("$ " + collapse(command)), bounded(command))
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "Read":
            guard let raw = str("file_path") ?? str("notebook_path") else { return (tool, nil) }
            let path = standardize(raw, cwd: cwd)
            return (clipKeepingTail("\(tool) \(relative(path, to: cwd))"), "\(tool) \(sanitize(path))")
        case "Grep", "Glob":
            guard let pattern = str("pattern") else { return (tool, nil) }
            return (clip("\(tool) \(collapse(pattern))"), bounded(pattern))
        default:
            // Unknown tool: show a bounded rendering of the whole input rather than only its name.
            guard let input, let data = try? JSONEncoder().encode(input), let text = String(data: data, encoding: .utf8) else {
                return (clip(tool), nil)
            }
            return (clip(tool), bounded(text))
        }
    }

    /// Full text up to `detailLimit`, with an explicit marker when anything is cut off. Display-hostile characters are replaced.
    private static func bounded(_ text: String) -> String {
        let clean = sanitize(text)
        guard clean.count > detailLimit else { return clean }
        let hidden = clean.count - detailLimit
        return String(clean.prefix(detailLimit)) + "\n… [TRUNCATED: \(hidden) more characters not shown. Review in the terminal before allowing]"
    }

    /// Replaces control and bidi/format characters (other than newline and tab) that could disguise what is shown.
    private static func sanitize(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { u in
            if u == "\n" || u == "\t" { return u }
            switch u.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return "\u{FFFD}"
            default: return u
            }
        }))
    }

    private static func collapse(_ s: String) -> String { s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }

    private static func clip(_ s: String) -> String {
        s.count <= summaryLimit ? s : String(s.prefix(summaryLimit - 1)) + "…"
    }

    /// Keeps the end of a long path (the file and its nearest directories), which is what identifies the target.
    private static func clipKeepingTail(_ s: String) -> String {
        s.count <= summaryLimit ? s : "…" + String(s.suffix(summaryLimit - 1))
    }

    /// Resolves `.` and `..` (and relative paths against cwd) so a path cannot look like it is inside the project when it is not.
    private static func standardize(_ path: String, cwd: String) -> String {
        let absolute = path.hasPrefix("/") || cwd.isEmpty ? path : cwd + "/" + path
        return (absolute as NSString).standardizingPath
    }

    private static func relative(_ path: String, to cwd: String) -> String {
        guard !cwd.isEmpty else { return path }
        let base = (cwd as NSString).standardizingPath
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}

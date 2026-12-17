import Foundation
import LedgeProto

enum ToolSummarizer {
    static let summaryLimit = 160
    static let detailLimit = 2000
    private static let visibleLines = 15
    /// Blank-rendering letters and symbols that are not in the space-separator category.
    private static let blankScalars: Set<Unicode.Scalar> = ["\u{115F}", "\u{1160}", "\u{2800}", "\u{3164}", "\u{FFA0}"]

    /// One-line description of a tool call for cards and the approval dialog. Never logged (it contains the command).
    /// The approval dialog is a security boundary: `detail` must show everything the user is agreeing to,
    /// or say plainly that it does not.
    static func summarize(tool: String, input: JSONValue?, cwd: String) -> (summary: String, detail: String?) {
        func str(_ key: String) -> String? { input?[key]?.stringValue }
        switch tool {
        case "Bash":
            guard let command = str("command") else { return (tool, nil) }
            // Warnings go first so they are on screen; the command is never the only field that changes what runs.
            var warnings = ""
            if input?["dangerouslyDisableSandbox"] == .bool(true) { warnings += "⚠ SANDBOX DISABLED for this command\n" }
            let lines = command.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).count
            if lines > visibleLines { warnings += "⚠ \(lines) lines — scroll to read all\n" }
            return (clip(sanitize("$ " + collapse(command))), warnings + bounded(command) + fullInput(input, besides: ["command"]))
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "Read":
            // Each tool acts on exactly one key; show that one, and never fall through to a different key.
            let key = tool == "NotebookEdit" ? "notebook_path" : "file_path"
            guard let raw = str(key) else { return (tool, nil) }
            let path = standardize(raw, cwd: cwd)
            var detail = "\(tool) \(sanitize(path))"
            let real = resolveSymlinks(path)
            if real != path { detail += "\n⚠ resolves via symlink to \(sanitize(real))" }
            // Show a project-relative name only when both the lexical and the real location are inside the project.
            let inside = real == path ? relative(path, to: cwd) : path
            return (clipKeepingTail(sanitize("\(tool) \(inside)")), detail + fullInput(input, besides: [key]))
        case "Grep", "Glob":
            guard let pattern = str("pattern") else { return (tool, nil) }
            return (clip(sanitize("\(tool) \(collapse(pattern))")), bounded(pattern) + fullInput(input, besides: ["pattern"]))
        default:
            // Unknown tool: show a bounded rendering of the whole input rather than only its name.
            guard let input, let data = try? JSONEncoder().encode(input), let text = String(data: data, encoding: .utf8) else {
                return (clip(sanitize(tool)), nil)
            }
            return (clip(sanitize(tool)), bounded(text))
        }
    }

    /// Every input field not already shown (e.g. a Grep `path`, a Write `content`), bounded, so nothing is left out silently.
    private static func fullInput(_ input: JSONValue?, besides shown: [String]) -> String {
        guard case .object(var fields)? = input else { return "" }
        for k in shown { fields[k] = nil }
        guard !fields.isEmpty, let data = try? JSONEncoder().encode(JSONValue.object(fields)),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return "\nOther fields: " + bounded(text)
    }

    private static func resolveSymlinks(_ path: String) -> String {
        // realpath() the longest existing ancestor (the target itself may not exist yet), then re-append the rest.
        var existing = path
        var rest: [String] = []
        var st = stat()
        // lstat, not access: a dangling symlink "exists" as a link and must not be skipped over.
        while existing.count > 1, lstat(existing, &st) != 0 {
            rest.insert((existing as NSString).lastPathComponent, at: 0)
            existing = (existing as NSString).deletingLastPathComponent
        }
        guard let resolved = realpath(existing, nil) else {
            // The link exists but its target does not (dangling): a write would create the target. Say where it points.
            var buf = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
            let n = readlink(existing, &buf, buf.count - 1)
            let target = n > 0 ? String(cString: buf) : "?"
            return "\(existing) -> \(target) (dangling symlink; final destination NOT resolved, check it in the terminal before allowing)" + (rest.isEmpty ? "" : "/" + rest.joined(separator: "/"))
        }
        defer { free(resolved) }
        return ([String(cString: resolved)] + rest).reduce("") { $0.isEmpty ? $1 : ($0 == "/" ? "/" + $1 : $0 + "/" + $1) }
    }

    /// Full text up to `detailLimit`, with an explicit marker when anything is cut off. Display-hostile characters are replaced.
    private static func bounded(_ text: String) -> String {
        let clean = collapseBlankRuns(sanitize(text))
        guard clean.count > detailLimit else { return clean }
        let hidden = clean.count - detailLimit
        return String(clean.prefix(detailLimit)) + "\n… [TRUNCATED: \(hidden) more characters not shown. Review in the terminal before allowing]"
    }

    /// Three or more blank lines in a row become one marker, so padding cannot push the rest of the text out of view.
    private static func collapseBlankRuns(_ text: String) -> String {
        var out: [Substring] = []
        var blank: [Substring] = []
        func flush() {
            if blank.count >= 3 { out.append("⋮ [\(blank.count) blank lines]") } else { out += blank }
            blank = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.allSatisfy(\.isWhitespace) { blank.append(line) } else { flush(); out.append(line) }
        }
        flush()
        return out.joined(separator: "\n")
    }

    /// Replaces control, bidi/format and look-alike space characters (other than space, newline and tab) that could
    /// disguise what is shown.
    static func sanitize(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { u in
            if u == "\n" || u == "\t" || u == " " { return u }
            if blankScalars.contains(u) { return "\u{FFFD}" }
            switch u.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator: return "\u{FFFD}"
            default: return u
            }
        }))
    }

    /// Splits on the shell's own whitespace only, so a look-alike space survives to be replaced by `sanitize`.
    private static func collapse(_ s: String) -> String {
        s.unicodeScalars.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
            .map { String($0) }.joined(separator: " ")
    }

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

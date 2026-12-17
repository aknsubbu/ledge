import Foundation
import LedgeProto

enum ToolSummarizer {
    static let summaryLimit = 160
    static let detailLimit = 2000
    /// What the approval dialog shows without scrolling, estimated on the narrow side.
    private static let visibleLines = 15
    private static let columns = 60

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
            let shown = bounded(command)
            let rows = shown.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
                .reduce(0) { $0 + max(1, ($1.count + columns - 1) / columns) }
            if rows > visibleLines { warnings += "⚠ \(rows) lines — scroll to read all\n" }
            return (clip(sanitize("$ " + collapse(command))), warnings + shown + fullInput(input, besides: ["command"]))
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "Read":
            // Each tool acts on exactly one key; show that one, and never fall through to a different key.
            let key = tool == "NotebookEdit" ? "notebook_path" : "file_path"
            guard let raw = str(key) else { return (tool, nil) }
            let path = standardize(raw, cwd: cwd)
            var detail = "\(tool) \(sanitize(path))"
            // From the path as written: the kernel follows a symlink before applying the `..` after it.
            let real = resolveSymlinks(absolute(raw, cwd: cwd))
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

    static func resolveSymlinks(_ path: String) -> String {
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
        // What does not exist yet cannot be a symlink, so `.` and `..` in it apply as written.
        return rest.reduce(String(cString: resolved)) { base, name in
            switch name {
            case ".": return base
            case "..": return (base as NSString).deletingLastPathComponent
            default: return base == "/" ? "/" + name : base + "/" + name
            }
        }
    }

    /// Full text up to `detailLimit`, with an explicit marker when anything is cut off. Display-hostile characters are replaced.
    private static func bounded(_ text: String) -> String {
        let clean = collapseBlankRuns(sanitize(text))
        // Counted in scalars: any number of combining marks is still one `Character`.
        let scalars = clean.unicodeScalars
        guard scalars.count > detailLimit else { return clean }
        let hidden = scalars.count - detailLimit
        return String(String.UnicodeScalarView(scalars.prefix(detailLimit))) + "\n… [TRUNCATED: \(hidden) more characters not shown. Review in the terminal before allowing]"
    }

    /// Three or more blank lines in a row become one marker, so padding cannot push the rest of the text out of view.
    private static func collapseBlankRuns(_ text: String) -> String {
        var out: [Substring] = []
        var blank: [Substring] = []
        func flush() {
            let kind = blank.contains { $0.contains("\u{FFFD}") } ? "blank or unprintable" : "blank"
            if blank.count >= 3 { out.append("⋮ [\(blank.count) \(kind) lines]") } else { out += blank }
            blank = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.allSatisfy({ $0.isWhitespace || $0 == "\u{FFFD}" }) { blank.append(line) } else { flush(); out.append(line) }
        }
        flush()
        return out.joined(separator: "\n")
    }

    /// Replaces control, bidi/format, invisible and look-alike space characters (other than space, newline, tab and
    /// the emoji selector) that could disguise what is shown.
    static func sanitize(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { u in
            if u == "\n" || u == "\t" || u == " " || u == "\u{FE0F}" { return u }
            // U+2800 is the blank braille pattern, a symbol that draws nothing.
            if u.properties.isDefaultIgnorableCodePoint || u == "\u{2800}" { return "\u{FFFD}" }
            switch u.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator, .privateUse, .unassigned, .surrogate:
                return "\u{FFFD}"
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
    static func clipKeepingTail(_ s: String) -> String {
        s.count <= summaryLimit ? s : "…" + String(s.suffix(summaryLimit - 1))
    }

    /// Resolves `.` and `..` (and relative paths against cwd) so a path cannot look like it is inside the project when it is not.
    static func standardize(_ path: String, cwd: String) -> String {
        (absolute(path, cwd: cwd) as NSString).standardizingPath
    }

    static func absolute(_ path: String, cwd: String) -> String {
        path.hasPrefix("/") || cwd.isEmpty ? path : cwd + "/" + path
    }

    private static func relative(_ path: String, to cwd: String) -> String {
        guard !cwd.isEmpty else { return path }
        let base = (cwd as NSString).standardizingPath
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}

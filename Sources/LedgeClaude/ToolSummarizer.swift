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
                .reduce(0) { total, line in total + max(1, (line.reduce(0) { $0 + width($1) } + columns - 1) / columns) }
            if rows > visibleLines { warnings += "⚠ \(rows) lines — scroll to read all\n" }
            return (clip(sanitize("$ " + collapse(command))), warnings + shown + fullInput(input, besides: ["command"]))
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "Read":
            // Each tool acts on exactly one key; show that one, and never fall through to a different key.
            let key = tool == "NotebookEdit" ? "notebook_path" : "file_path"
            guard let raw = str(key) else { return (tool, nil) }
            let path = standardize(raw, cwd: cwd)
            var detail = "\(tool) \(sanitize(path))"
            let elsewhere = destinations(of: raw, cwd: cwd, shown: path)
            for real in elsewhere { detail += "\n⚠ resolves via symlink to \(sanitize(real))" }
            // Show a project-relative name only when both the lexical and the real location are inside the project.
            let inside = elsewhere.isEmpty ? relative(path, to: cwd) : path
            return (clipKeepingTail(sanitize("\(tool) \(inside)")), detail + fullInput(input, besides: [key]))
        case "Grep", "Glob":
            guard let pattern = str("pattern") else { return (tool, nil) }
            return (clip(sanitize("\(tool) \(collapse(pattern))")), bounded(pattern) + fullInput(input, besides: ["pattern"]))
        default:
            // Unknown tool: show a bounded rendering of the whole input rather than only its name.
            return (clip(sanitize(tool)), rawDetail(input))
        }
    }

    private static func rawDetail(_ input: JSONValue?) -> String? {
        guard let input, let data = try? JSONEncoder().encode(input) else { return nil }
        return bounded(String(decoding: data, as: UTF8.self))
    }

    /// Every input field not already shown (e.g. a Grep `path`, a Write `content`), bounded, so nothing is left out silently.
    private static func fullInput(_ input: JSONValue?, besides shown: [String]) -> String {
        guard case .object(var fields)? = input else { return "" }
        for k in shown { fields[k] = nil }
        guard !fields.isEmpty, let data = try? JSONEncoder().encode(JSONValue.object(fields)),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return "\nOther fields: " + bounded(text)
    }

    /// Where `raw` really leads when that is not `shown`, the path the dialog prints. Some tools tidy a path before
    /// opening it and some hand it to the kernel, which follows a symlink before applying the `..` after it, so both
    /// readings are resolved.
    static func destinations(of raw: String, cwd: String, shown: String) -> [String] {
        var found: [String] = []
        for candidate in [shown, absolute(raw, cwd: cwd)] {
            let real = resolveSymlinks(candidate)
            if real != shown, !found.contains(real) { found.append(real) }
        }
        return found
    }

    /// Walks an absolute path one component at a time, as the kernel does, so a link is followed wherever it sits,
    /// even behind a directory that does not exist yet.
    private static func resolveSymlinks(_ path: String) -> String {
        // By scalar, as the kernel reads bytes: "/" followed by a combining mark is one `Character` that is not "/".
        guard path.unicodeScalars.first == "/" else { return path }
        var resolved = "/"
        let names = path.unicodeScalars.split(separator: "/").map { String($0) }
        for (index, name) in names.enumerated() {
            if name == "." { continue }
            if name == ".." { resolved = (resolved as NSString).deletingLastPathComponent; continue }
            let next = resolved == "/" ? "/" + name : resolved + "/" + name
            var st = stat()
            guard lstat(next, &st) == 0, st.st_mode & S_IFMT == S_IFLNK else { resolved = next; continue }
            if let real = realpath(next, nil) {
                resolved = String(cString: real)
                free(real)
                continue
            }
            // The link exists but its target does not (dangling): a write would create the target. Say where it points.
            var buf = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
            let n = readlink(next, &buf, buf.count - 1)
            let target = n > 0 ? String(cString: buf) : "?"
            let rest = names.dropFirst(index + 1).joined(separator: "/")
            return "\(next) -> \(target) (dangling symlink; final destination NOT resolved, check it in the terminal before allowing)"
                + (rest.isEmpty ? "" : "/" + rest)
        }
        return resolved
    }

    /// Full text up to `detailLimit`, with an explicit marker when anything is cut off. Display-hostile characters are replaced.
    private static func bounded(_ text: String) -> String {
        limitText(collapseBlankRuns(sanitize(text)), limit: detailLimit)
    }

    fileprivate static func limitText(_ clean: String, limit: Int) -> String {
        // Counted in scalars: any number of combining marks is still one `Character`.
        let scalars = clean.unicodeScalars
        guard scalars.count > limit else { return clean }
        let hidden = scalars.count - limit
        return String(String.UnicodeScalarView(scalars.prefix(limit))) + "\n… [TRUNCATED: \(hidden) more characters not shown. Review in the terminal before allowing]"
    }

    /// Three or more blank lines in a row become one marker, so padding cannot push the rest of the text out of view.
    fileprivate static func collapseBlankRuns(_ text: String) -> String {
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

    /// Columns a scalar takes on screen, rounded up: a tab, then East Asian wide ranges and emoji.
    private static func width(_ u: Unicode.Scalar) -> Int {
        if u == "\t" { return 8 }
        if u.properties.isEmojiPresentation { return 2 }
        switch u.value {
        case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFF00...0xFF60, 0x20000...0x3FFFD: return 2
        default: return 1
        }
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
        path.unicodeScalars.first == "/" || cwd.isEmpty ? path : cwd + "/" + path
    }

    private static func relative(_ path: String, to cwd: String) -> String {
        guard !cwd.isEmpty else { return path }
        let base = (cwd as NSString).standardizingPath
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }
}

extension ToolSummarizer {
    struct Review {
        var summary: String
        var detail: String?
        var note: String?
        var changes: [ApprovalChange]?
    }

    static func review(tool: String, input: JSONValue?, cwd: String) -> Review {
        var fields = input?.objectValue ?? [:]
        var note: String?
        var edits: [ApprovalChange]?
        if tool == "Bash", let description = fields["description"]?.stringValue {
            note = String(sanitize(description).replacingOccurrences(of: "\n", with: " ").prefix(300))
            fields["description"] = nil
        } else if fields[tool == "NotebookEdit" ? "notebook_path" : "file_path"]?.stringValue != nil {
            edits = extract(tool, from: &fields)
        }
        let remaining = edits == nil && note == nil ? input : .object(fields)
        let (summary, detail) = summarize(tool: tool, input: remaining, cwd: cwd)
        var result = Review(summary: summary, detail: detail ?? rawDetail(remaining), note: note)
        if let edits { result.render(edits) }
        return result
    }

    private static func extract(_ tool: String, from fields: inout [String: JSONValue]) -> [ApprovalChange]? {
        let keys = ["old_string", "new_string", "replace_all"]
        func edit(_ object: [String: JSONValue]) -> ApprovalChange? {
            guard let before = object["old_string"]?.stringValue, let after = object["new_string"]?.stringValue,
                  object["replace_all"] == nil || object["replace_all"]?.boolValue != nil else { return nil }
            return ApprovalChange(before: before, after: after, everyMatch: object["replace_all"] == .bool(true) ? true : nil)
        }
        switch tool {
        case "Edit":
            guard let change = edit(fields) else { return nil }
            for key in keys { fields[key] = nil }
            return [change]
        case "MultiEdit":
            guard let edits = fields["edits"]?.arrayValue, !edits.isEmpty else { return nil }
            var changes: [ApprovalChange] = []
            for item in edits {
                guard let object = item.objectValue, object.keys.allSatisfy(keys.contains),
                      let change = edit(object) else { return nil }
                changes.append(change)
            }
            fields["edits"] = nil
            return changes
        case "Write", "NotebookEdit":
            let key = tool == "Write" ? "content" : "new_source"
            guard let text = fields[key]?.stringValue else { return nil }
            fields[key] = nil
            return [ApprovalChange(before: "", after: text)]
        default: return nil
        }
    }
}

extension ToolSummarizer.Review {
    mutating func render(_ edits: [ApprovalChange]) {
        var truncated = edits.count > 20
        var replaced = false
        func side(_ text: String) -> String {
            let clean = ToolSummarizer.sanitize(text)
            if clean != text { replaced = true }
            let collapsed = ToolSummarizer.collapseBlankRuns(clean)
            if collapsed.unicodeScalars.count > 4000 { truncated = true }
            return ToolSummarizer.limitText(collapsed, limit: 4000)
        }
        changes = edits.prefix(20).map {
            ApprovalChange(before: side($0.before), after: side($0.after), everyMatch: $0.everyMatch)
        }
        if !replaced {
            replaced = edits.dropFirst(20).contains {
                ToolSummarizer.sanitize($0.before) != $0.before || ToolSummarizer.sanitize($0.after) != $0.after
            }
        }
        if truncated { detail? += "\n⚠ TRUNCATED changes — review in the terminal before allowing" }
        if replaced { detail? += "\n⚠ unprintable characters replaced — changes may look identical" }
    }
}

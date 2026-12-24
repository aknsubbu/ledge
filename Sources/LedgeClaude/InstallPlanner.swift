import Foundation
import LedgeProto

/// Command strings exactly as written into Claude's settings (e.g. `~/.ledge/bin/ledge-hook`).
public struct ShimPaths: Sendable, Equatable {
    public var hook: String
    public var statusline: String
    public init(hook: String, statusline: String) {
        self.hook = hook
        self.statusline = statusline
    }
}

public struct InstallConfig: Sendable, Equatable {
    public var approvalTimeoutSec: Int
    public init(approvalTimeoutSec: Int = 50) { self.approvalTimeoutSec = approvalTimeoutSec }
}

public enum PlanError: Error, Equatable {
    case notAnObject
    case malformed(String)
}

public struct PlannedInstall: Sendable, Equatable {
    public var plan: InstallPlan
    public var newSettings: JSONValue
}

/// Pure merge/unmerge of Ledge's hook and statusLine entries into a Claude `settings.json` value.
public enum InstallPlanner {
    /// Index 3.5 order: the one blocking event first, then the async ones.
    public static let hookEvents = [
        "PermissionRequest", "SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse",
        "PostToolUse", "PostToolUseFailure", "Notification", "Stop",
    ]
    /// Written when the user's statusLine has no refresh interval, so usage keeps updating while idle (S3).
    public static let refreshIntervalSec = 5

    // The app writes a home-relative path, the CLI an absolute one, and people edit settings by hand. Match the whole
    // command (executable plus its argument) however the home folder is spelled, and nothing more.
    static func matchesShim(_ command: String, executable: String, argument: String? = nil) -> Bool {
        guard !executable.isEmpty else { return false }
        var rest = Substring(command.trimmingCharacters(in: .whitespaces))
        if let argument {
            guard rest.hasSuffix(argument) else { return false }
            rest = rest.dropLast(argument.count)
            guard rest.last?.isWhitespace == true else { return false }
            while rest.last?.isWhitespace == true { rest = rest.dropLast() }
        }
        if rest.count > 1, let quote = rest.first, quote == "\"" || quote == "'", rest.last == quote {
            rest = rest.dropFirst().dropLast()
        }
        let home = home(of: executable)
        return expandHome(String(rest), home) == expandHome(executable, home)
    }

    /// The home folder the shim is installed under. `uninstall.sh --home` may name someone else's.
    private static func home(of executable: String) -> String {
        guard executable.hasPrefix("/"), let end = executable.range(of: "/.ledge/bin/", options: .backwards) else {
            return NSHomeDirectory()
        }
        return String(executable[..<end.lowerBound])
    }

    private static func expandHome(_ path: String, _ home: String) -> String {
        for prefix in ["~/", "$HOME/", "${HOME}/"] where path.hasPrefix(prefix) {
            return home + "/" + path.dropFirst(prefix.count)
        }
        return path
    }

    /// True if our status line is run anywhere in the command. Saving such a command as the user's "original" would
    /// make the wrapper run itself without end.
    static func runsStatusline(_ command: String, shim: ShimPaths) -> Bool {
        for name in ["/.ledge/bin/ledge-statusline", shim.statusline] where !name.isEmpty {
            var rest = command[...]
            while let found = rest.range(of: name) {
                rest = rest[found.upperBound...]
                // `ledge-statusline-custom` and friends are somebody else's programs.
                guard let next = rest.first, next.isLetter || next.isNumber || "-_.".contains(next) else { return true }
            }
        }
        return false
    }

    private static func ownsHook(_ entry: JSONValue, event: String, shim: ShimPaths) -> Bool {
        guard hookEvents.contains(event), entry["type"]?.stringValue == "command",
              let command = entry["command"]?.stringValue else { return false }
        return matchesShim(command, executable: shim.hook, argument: event)
    }

    public static func plan(settings: JSONValue, shim: ShimPaths, cfg: InstallConfig) throws -> InstallPlan {
        try planned(settings: settings, shim: shim, cfg: cfg).plan
    }

    /// `plan.settingsPath` is left empty; the service fills it in.
    public static func planned(settings: JSONValue, shim: ShimPaths, cfg: InstallConfig, includeDiff: Bool = true) throws -> PlannedInstall {
        guard case .object(var root) = settings else { throw PlanError.notAnObject }
        var changes: [InstallChange] = []
        var warnings: [String] = []

        if root["disableAllHooks"]?.boolValue == true { warnings.append("disableAllHooks is true; Ledge hooks will not run") }

        var hooksObj: [String: JSONValue] = [:]
        if let h = root["hooks"] {
            guard case .object(let o) = h else { throw PlanError.malformed("hooks is not an object") }
            hooksObj = o
        }
        var hooksChanged = false

        for event in hookEvents {
            var groups: [JSONValue] = []
            if let g = hooksObj[event] {
                guard case .array(let a) = g else { throw PlanError.malformed("hooks.\(event) is not an array") }
                groups = a
            }
            let desired = desiredHook(event: event, shim: shim, cfg: cfg)
            var found = false, updated = false, foreign = false
            for gi in groups.indices {
                guard var group = groups[gi].objectValue, var entries = group["hooks"]?.arrayValue else { continue }
                var groupChanged = false
                for hi in entries.indices {
                    guard ownsHook(entries[hi], event: event, shim: shim) else {
                        foreign = true
                        continue
                    }
                    found = true
                    if entries[hi] != desired {
                        entries[hi] = desired
                        groupChanged = true
                        updated = true
                    }
                }
                if groupChanged {
                    group["hooks"] = .array(entries)
                    groups[gi] = .object(group)
                }
            }
            if event == "PermissionRequest", foreign {
                warnings.append("Another PermissionRequest hook is configured; decision order is undefined")
            }
            if !found {
                groups.append(.object(["hooks": .array([desired])]))
                changes.append(InstallChange(kind: .addHook, event: event, detail: "Add \(event) hook"))
            } else if updated {
                changes.append(InstallChange(kind: .addHook, event: event, detail: "Update \(event) hook"))
            } else {
                continue
            }
            hooksObj[event] = .array(groups)
            hooksChanged = true
        }
        if hooksChanged { root["hooks"] = .object(hooksObj) }

        planStatusLine(&root, shim: shim, changes: &changes, warnings: &warnings)

        let newSettings = JSONValue.object(root)
        let diff = includeDiff ? unifiedDiff(old: canonicalText(settings), new: canonicalText(newSettings)) : ""
        let plan = InstallPlan(
            settingsPath: "", alreadyInstalled: !changes.contains { $0.kind != .keep },
            diff: diff, changes: changes, warnings: warnings
        )
        return PlannedInstall(plan: plan, newSettings: newSettings)
    }

    static func desiredHook(event: String, shim: ShimPaths, cfg: InstallConfig) -> JSONValue {
        let command = JSONValue.string("\(shim.hook) \(event)")
        if event == "PermissionRequest" {
            return .object(["type": .string("command"), "command": command, "timeout": .int(cfg.approvalTimeoutSec + 20)])
        }
        return .object(["type": .string("command"), "command": command, "async": .bool(true)])
    }

    private static func planStatusLine(_ root: inout [String: JSONValue], shim: ShimPaths,
                                       changes: inout [InstallChange], warnings: inout [String]) {
        guard let existing = root["statusLine"] else {
            root["statusLine"] = .object([
                "type": .string("command"), "command": .string(shim.statusline),
                "refreshInterval": .int(refreshIntervalSec),
            ])
            changes.append(InstallChange(kind: .replaceStatusLine, detail: "Add statusLine wrapper"))
            return
        }
        guard case .object(var sl) = existing, sl["type"]?.stringValue == "command" else {
            let type = existing["type"]?.stringValue ?? "unknown"
            warnings.append("statusLine type \(type) is not supported; usage metrics unavailable")
            changes.append(InstallChange(kind: .keep, detail: "Keep statusLine (type \(type) is not supported)"))
            return
        }
        let current = sl["command"]?.stringValue
        if let current, matchesShim(current, executable: shim.statusline) {
            guard current != shim.statusline else { return }
            sl["command"] = .string(shim.statusline)
            root["statusLine"] = .object(sl)
            changes.append(InstallChange(kind: .replaceStatusLine, detail: "Update statusLine wrapper command"))
            return
        }
        if let current, runsStatusline(current, shim: shim) {
            changes.append(InstallChange(kind: .keep, detail: "Keep statusLine (it already runs Ledge's status line)"))
            return
        }
        sl["command"] = .string(shim.statusline)
        if sl["refreshInterval"] == nil { sl["refreshInterval"] = .int(refreshIntervalSec) }
        root["statusLine"] = .object(sl)
        changes.append(InstallChange(kind: .replaceStatusLine, detail: "Wrap existing statusLine command (original is preserved)"))
    }

    // MARK: uninstall

    public struct Uninstalled: Sendable, Equatable {
        public var settings: JSONValue
        public var changed: Bool
    }

    /// Removes only our entries. A statusLine that is ours is replaced by `savedStatusLine` when given, else removed.
    public static func uninstalled(settings: JSONValue, shim: ShimPaths, savedStatusLine: JSONValue?) throws -> Uninstalled {
        guard case .object(var root) = settings else { throw PlanError.notAnObject }
        var changed = false

        if let h = root["hooks"] {
            guard case .object(var hooksObj) = h else { throw PlanError.malformed("hooks is not an object") }
            var removedAny = false
            for (event, value) in hooksObj {
                guard case .array(var groups) = value else { continue }
                var groupsChanged = false
                var kept: [JSONValue] = []
                for group in groups {
                    guard var g = group.objectValue, let entries = g["hooks"]?.arrayValue else { kept.append(group); continue }
                    let remaining = entries.filter { entry in
                        !ownsHook(entry, event: event, shim: shim)
                    }
                    if remaining.count == entries.count { kept.append(group); continue }
                    groupsChanged = true
                    if remaining.isEmpty { continue }
                    g["hooks"] = .array(remaining)
                    kept.append(.object(g))
                }
                guard groupsChanged else { continue }
                removedAny = true
                groups = kept
                hooksObj[event] = groups.isEmpty ? nil : .array(groups)
            }
            if removedAny {
                changed = true
                root["hooks"] = hooksObj.isEmpty ? nil : .object(hooksObj)
            }
        }

        if let sl = root["statusLine"], let cmd = sl["command"]?.stringValue, sl["type"]?.stringValue == "command", matchesShim(cmd, executable: shim.statusline) {
            root["statusLine"] = savedStatusLine
            changed = true
        }
        return Uninstalled(settings: .object(root), changed: changed)
    }

    // MARK: rendering

    /// Sorted keys, 2-space indent, `"key": value`, empty containers as `{}` / `[]`.
    public static func canonicalText(_ value: JSONValue) -> String {
        var out = ""
        render(value, indent: 0, into: &out)
        return out
    }

    private static func scalar(_ v: JSONValue) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        guard let data = try? enc.encode(v) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func render(_ v: JSONValue, indent: Int, into out: inout String) {
        let pad = String(repeating: "  ", count: indent), inner = pad + "  "
        switch v {
        case .object(let o) where !o.isEmpty:
            out += "{\n"
            let keys = o.keys.sorted()
            for (n, k) in keys.enumerated() {
                out += inner + scalar(.string(k)) + ": "
                render(o[k]!, indent: indent + 1, into: &out)
                out += n == keys.count - 1 ? "\n" : ",\n"
            }
            out += pad + "}"
        case .array(let a) where !a.isEmpty:
            out += "[\n"
            for (n, e) in a.enumerated() {
                out += inner
                render(e, indent: indent + 1, into: &out)
                out += n == a.count - 1 ? "\n" : ",\n"
            }
            out += pad + "]"
        case .object: out += "{}"
        case .array: out += "[]"
        default: out += scalar(v)
        }
    }

    /// Unified line diff with 3 lines of context; empty when the texts are equal.
    public static func unifiedDiff(old: String, new: String, context: Int = 3) -> String {
        if old == new { return "" }
        let a = old.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let b = new.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let n = a.count, m = b.count
        var lcs = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        var ops: [(tag: Character, text: String)] = []
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] { ops.append((" ", a[i])); i += 1; j += 1 }
            else if i < n, j == m || lcs[i + 1][j] >= lcs[i][j + 1] { ops.append(("-", a[i])); i += 1 }
            else { ops.append(("+", b[j])); j += 1 }
        }
        let changedIdx = ops.indices.filter { ops[$0].tag != " " }
        var out = ["--- settings.json", "+++ settings.json (after install)"]
        var k = 0
        while k < changedIdx.count {
            var start = max(0, changedIdx[k] - context)
            var end = min(ops.count - 1, changedIdx[k] + context)
            var next = k + 1
            while next < changedIdx.count, changedIdx[next] - context <= end + 1 {
                end = min(ops.count - 1, changedIdx[next] + context)
                next += 1
            }
            start = max(0, start)
            var oldStart = 1, newStart = 1
            for op in ops[..<start] { if op.tag != "+" { oldStart += 1 }; if op.tag != "-" { newStart += 1 } }
            let slice = ops[start...end]
            let oldCount = slice.filter { $0.tag != "+" }.count
            let newCount = slice.filter { $0.tag != "-" }.count
            out.append("@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@")
            for op in slice { out.append("\(op.tag)\(op.text)") }
            k = next
        }
        return out.joined(separator: "\n") + "\n"
    }
}

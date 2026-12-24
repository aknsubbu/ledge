import Foundation
import LedgeCore
import LedgeProto

/// Pure merge/unmerge of Ledge's hook entries into Codex, Copilot, Antigravity, and Grok config files.
public enum AgentHookPlanner {
    private static let copilotMatcher = "bash|write_bash|edit|create|apply_patch|str_replace_editor"
    private static let antigravityMatcher =
        "run_command|send_command_input|write_to_file|replace_file_content|multi_replace_file_content|edit_file|code_action|file_change"

    /// Resolves an agent's hook config path. `CODEX_HOME` / `COPILOT_HOME` win; otherwise `LEDGE_HOME` refuses real paths.
    public static func configPath(
        _ agent: AgentKind,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        env: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> URL {
        switch agent {
        case .claude:
            return try InstallerService.defaultSettingsPath(env: env, home: home)
        case .codex:
            if let dir = env["CODEX_HOME"], !dir.isEmpty {
                return URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("hooks.json")
            }
            try refuseIfLedgeHomeSet(env)
            return home.appendingPathComponent(".codex", isDirectory: true).appendingPathComponent("hooks.json")
        case .copilot:
            if let dir = env["COPILOT_HOME"], !dir.isEmpty {
                return URL(fileURLWithPath: dir, isDirectory: true)
                    .appendingPathComponent("hooks", isDirectory: true)
                    .appendingPathComponent("ledge.json")
            }
            try refuseIfLedgeHomeSet(env)
            return home.appendingPathComponent(".copilot", isDirectory: true)
                .appendingPathComponent("hooks", isDirectory: true)
                .appendingPathComponent("ledge.json")
        case .antigravity:
            try refuseIfLedgeHomeSet(env)
            return home.appendingPathComponent(".gemini", isDirectory: true)
                .appendingPathComponent("config", isDirectory: true)
                .appendingPathComponent("hooks.json")
        case .grok:
            try refuseIfLedgeHomeSet(env)
            return home.appendingPathComponent(".grok", isDirectory: true)
                .appendingPathComponent("hooks", isDirectory: true)
                .appendingPathComponent("ledge.json")
        }
    }

    /// Computes the diff and updated config JSON for installing `agent`'s Ledge hook using absolute `hook` path.
    public static func planned(_ agent: AgentKind, config: JSONValue, hook: String, holdSec: Int, includeDiff: Bool = true) throws -> PlannedInstall {
        guard case .object(var root) = config else { throw PlanError.notAnObject }
        var changes: [InstallChange] = []

        switch agent {
        case .claude:
            throw PlanError.malformed("Use InstallPlanner for claude")
        case .codex:
            for event in CodexEvent.allCases {
                let entry: JSONValue
                if event == .permission {
                    entry = desiredHookEntry(agent: .codex, event: event.rawValue, hook: hook, holdSec: holdSec)
                } else {
                    // Keep lifecycle events in order. Only PermissionRequest waits for a user decision.
                    entry = .object([
                        "type": .string("command"),
                        "command": .string("\(shellQuoteIfNeeded(hook)) \(event.rawValue) --agent codex"),
                        "timeout": .int(2),
                    ])
                }
                try mergeGroupedHook(&root, event: event.rawValue, agent: .codex, hook: hook, desired: entry, changes: &changes)
            }
        case .grok:
            let entry = desiredHookEntry(agent: .grok, event: "PreToolUse", hook: hook, holdSec: holdSec, extra: ["failClosed": .bool(true)])
            try mergeGroupedHook(&root, event: "PreToolUse", agent: .grok, hook: hook, desired: entry, changes: &changes)
        case .copilot:
            let addedVersion = root["version"] == nil
            if addedVersion { root["version"] = .int(1) }
            try mergeFlatHook(&root, event: "permissionRequest", hook: hook, holdSec: holdSec, changes: &changes)
            if addedVersion, changes.isEmpty {
                changes.append(InstallChange(kind: .addHook, event: "permissionRequest", detail: "Set hooks version"))
            }
        case .antigravity:
            let entry = desiredHookEntry(agent: agent, event: "PreToolUse", hook: hook, holdSec: holdSec)
            try mergeGroupedHook(&root, event: "PreToolUse", agent: agent, hook: hook, desired: entry,
                                 container: "ledge", matcher: antigravityMatcher, changes: &changes)
        }

        let newSettings = JSONValue.object(root)
        let diff = includeDiff ? InstallPlanner.unifiedDiff(old: InstallPlanner.canonicalText(config), new: InstallPlanner.canonicalText(newSettings)) : ""
        let plan = InstallPlan(
            settingsPath: "",
            alreadyInstalled: !changes.contains { $0.kind != .keep },
            diff: diff,
            changes: changes,
            warnings: []
        )
        return PlannedInstall(plan: plan, newSettings: newSettings)
    }

    /// Removes only Ledge's hook entries for `agent`, preserving foreign hooks and unrelated keys.
    public static func uninstalled(_ agent: AgentKind, config: JSONValue, hook: String) throws -> InstallPlanner.Uninstalled {
        guard case .object(var root) = config else { throw PlanError.notAnObject }
        var changed = false

        switch agent {
        case .claude:
            throw PlanError.malformed("Use InstallPlanner for claude")
        case .codex:
            for event in CodexEvent.allCases {
                if try unmergeGroupedHook(&root, event: event.rawValue, agent: .codex, hook: hook) { changed = true }
            }
        case .grok:
            changed = try unmergeGroupedHook(&root, event: "PreToolUse", agent: .grok, hook: hook)
        case .copilot:
            changed = try unmergeFlatHook(&root, event: "permissionRequest", hook: hook)
        case .antigravity:
            changed = try unmergeGroupedHook(&root, event: "PreToolUse", agent: agent, hook: hook, container: "ledge")
        }

        return InstallPlanner.Uninstalled(settings: .object(root), changed: changed)
    }

    // MARK: - Helpers

    private static func refuseIfLedgeHomeSet(_ env: [String: String]) throws {
        if let ledgeHome = env["LEDGE_HOME"], !ledgeHome.isEmpty {
            throw LedgeError(code: .unavailable, message: "Refusing to touch real agent config while LEDGE_HOME is set")
        }
    }

    private static func desiredHookEntry(
        agent: AgentKind,
        event: String,
        hook: String,
        holdSec: Int,
        extra: [String: JSONValue] = [:]
    ) -> JSONValue {
        var obj: [String: JSONValue] = [
            "type": .string("command"),
            "command": .string("\(shellQuoteIfNeeded(hook)) \(event) --agent \(agent.rawValue) --wait \(holdSec + 10)"),
            "timeout": .int(holdSec + 20),
        ]
        for (k, v) in extra { obj[k] = v }
        return .object(obj)
    }

    private static func mergeGroupedHook(
        _ root: inout [String: JSONValue],
        event: String,
        agent: AgentKind,
        hook: String,
        desired: JSONValue,
        container: String = "hooks",
        matcher: String? = nil,
        changes: inout [InstallChange]
    ) throws {
        var hooksObj = try objectMember(root[container], name: container)
        let groups = try arrayMember(hooksObj[event], name: "\(container).\(event)")
        var desiredGroup: [String: JSONValue] = ["hooks": .array([desired])]
        desiredGroup["matcher"] = matcher.map(JSONValue.string)
        var installed = false
        var merged: [JSONValue] = []
        for group in groups {
            guard var obj = group.objectValue, let entries = obj["hooks"]?.arrayValue else {
                merged.append(group)
                continue
            }
            let foreign = entries.filter { !ownsEntry($0, event: event, agent: agent, hook: hook) }
            guard foreign.count != entries.count else {
                merged.append(group)
                continue
            }
            if !installed, foreign.isEmpty, obj["matcher"] == desiredGroup["matcher"] {
                obj["hooks"] = .array([desired])
                merged.append(.object(obj))
                installed = true
            } else if !foreign.isEmpty || obj.keys.contains(where: { $0 != "hooks" && $0 != "matcher" }) {
                obj["hooks"] = .array(foreign)
                merged.append(.object(obj))
            }
        }
        if !installed { merged.append(.object(desiredGroup)) }
        guard merged != groups else { return }
        hooksObj[event] = .array(merged)
        root[container] = .object(hooksObj)
        changes.append(InstallChange(kind: .addHook, event: event, detail: "Install \(event) hook"))
    }

    private static func unmergeGroupedHook(
        _ root: inout [String: JSONValue],
        event: String,
        agent: AgentKind,
        hook: String,
        container: String = "hooks"
    ) throws -> Bool {
        guard let h = root[container] else { return false }
        var hooksObj = try objectMember(h, name: container)
        guard let g = hooksObj[event], case .array(let groups) = g else { return false }

        var changed = false
        var kept: [JSONValue] = []
        for group in groups {
            guard var obj = group.objectValue, let entries = obj["hooks"]?.arrayValue else {
                kept.append(group)
                continue
            }
            let remaining = entries.filter { !ownsEntry($0, event: event, agent: agent, hook: hook) }
            if remaining.count == entries.count {
                kept.append(group)
                continue
            }
            changed = true
            if !remaining.isEmpty || obj.keys.contains(where: { $0 != "hooks" && $0 != "matcher" }) {
                obj["hooks"] = .array(remaining)
                kept.append(.object(obj))
            }
        }
        guard changed else { return false }
        hooksObj[event] = kept.isEmpty ? nil : .array(kept)
        root[container] = hooksObj.isEmpty ? nil : .object(hooksObj)
        return true
    }

    private static func mergeFlatHook(
        _ root: inout [String: JSONValue],
        event: String,
        hook: String,
        holdSec: Int,
        changes: inout [InstallChange]
    ) throws {
        var hooksObj = try objectMember(root["hooks"], name: "hooks")
        var entries = try arrayMember(hooksObj[event], name: "hooks.\(event)")
        let desired = JSONValue.object([
            "type": .string("command"),
            "command": .string("\(shellQuoteIfNeeded(hook)) \(event) --agent copilot --wait \(holdSec + 10)"),
            "timeoutSec": .int(holdSec + 20),
            "matcher": .string(copilotMatcher),
        ])

        var found = false
        var updated = false
        for i in entries.indices {
            guard ownsEntry(entries[i], event: event, agent: .copilot, hook: hook) else { continue }
            found = true
            if entries[i] != desired {
                entries[i] = desired
                updated = true
            }
        }

        if !found {
            entries.append(desired)
            changes.append(InstallChange(kind: .addHook, event: event, detail: "Add \(event) hook"))
        } else if updated {
            changes.append(InstallChange(kind: .addHook, event: event, detail: "Update \(event) hook"))
        } else {
            return
        }
        hooksObj[event] = .array(entries)
        root["hooks"] = .object(hooksObj)
    }

    private static func unmergeFlatHook(
        _ root: inout [String: JSONValue],
        event: String,
        hook: String
    ) throws -> Bool {
        guard let h = root["hooks"] else { return false }
        var hooksObj = try objectMember(h, name: "hooks")
        guard let e = hooksObj[event], case .array(let entries) = e else { return false }

        let remaining = entries.filter { !ownsEntry($0, event: event, agent: .copilot, hook: hook) }
        guard remaining.count != entries.count else { return false }

        hooksObj[event] = remaining.isEmpty ? nil : .array(remaining)
        root["hooks"] = hooksObj.isEmpty ? nil : .object(hooksObj)
        if root.count == 1, root["version"] == .int(1) {
            root["version"] = nil
        }
        return true
    }

    private static func objectMember(_ value: JSONValue?, name: String) throws -> [String: JSONValue] {
        guard let value else { return [:] }
        guard case .object(let obj) = value else { throw PlanError.malformed("\(name) is not an object") }
        return obj
    }

    private static func arrayMember(_ value: JSONValue?, name: String) throws -> [JSONValue] {
        guard let value else { return [] }
        guard case .array(let arr) = value else { throw PlanError.malformed("\(name) is not an array") }
        return arr
    }

    private static func ownsEntry(_ entry: JSONValue, event: String, agent: AgentKind, hook: String) -> Bool {
        guard entry["type"]?.stringValue == "command",
              let command = entry["command"]?.stringValue else { return false }
        return matchesOurHook(command, event: event, agent: agent, hook: hook)
    }

    /// True when `command` runs `hook` (with any home spelling) followed by `<event> --agent <agent>` and optional `--wait <n>`.
    static func matchesOurHook(_ command: String, event: String, agent: AgentKind, hook: String) -> Bool {
        var rest = Substring(command)
        var seenWait = false
        var seenAgent = false
        for _ in 0..<2 {
            var probe = rest
            guard let val = dropLastToken(&probe), let flag = dropLastToken(&probe) else { break }
            if flag == "--wait", !seenWait, let secs = Double(val), secs.isFinite, secs > 0 {
                seenWait = true
                rest = probe
            } else if flag == "--agent", !seenAgent, val == agent.rawValue {
                seenAgent = true
                rest = probe
            } else {
                break
            }
        }
        guard seenAgent, dropLastToken(&rest) == event else { return false }
        return InstallPlanner.matchesShim(String(rest), executable: hook)
    }

    private static func shellQuoteIfNeeded(_ path: String) -> String {
        let isSafeUnquoted = !path.isEmpty && path.utf8.allSatisfy { b in
            (b >= UInt8(ascii: "A") && b <= UInt8(ascii: "Z"))
                || (b >= UInt8(ascii: "a") && b <= UInt8(ascii: "z"))
                || (b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9"))
                || b == UInt8(ascii: "/") || b == UInt8(ascii: ".")
                || b == UInt8(ascii: "-") || b == UInt8(ascii: "_")
        }
        if isSafeUnquoted { return path }
        if !path.contains("'") { return "'\(path)'" }
        if !path.contains("\""), !path.contains("$"), !path.contains("`"), !path.contains("\\") {
            return "\"\(path)\""
        }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func dropLastToken(_ s: inout Substring) -> String? {
        while s.last?.isWhitespace == true { s = s.dropLast() }
        guard !s.isEmpty else { return nil }
        let end = s.endIndex
        while let c = s.last, !c.isWhitespace { s = s.dropLast() }
        let token = String(s.base[s.endIndex..<end])
        guard s.last?.isWhitespace == true else { return nil }
        while s.last?.isWhitespace == true { s = s.dropLast() }
        return token
    }
}

import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeClaude

@Suite struct AgentHookPlannerTests {
    static let newAgents: [AgentKind] = [.codex, .copilot, .antigravity, .grok]
    static let hookPath = "/tmp/ledge-test/bin/ledge-hook"
    static let codexObservers = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "Interrupt", "SessionEnd"]

    static func expectedFreshJSON(_ agent: AgentKind, hook: String = hookPath, holdSec: Int = 50) -> String {
        let wait = holdSec + 10
        let timeout = holdSec + 20
        switch agent {
        case .codex:
            let observers = codexObservers.map { event in
                #""\#(event)":[{"hooks":[{"type":"command","command":"\#(hook) \#(event) --agent codex","timeout":2}]}]"#
            }.joined(separator: ",")
            return #"{"hooks":{"PermissionRequest":[{"hooks":[{"type":"command","command":"\#(hook) PermissionRequest --agent codex --wait \#(wait)","timeout":\#(timeout)}]}],\#(observers)}}"#
        case .copilot:
            return #"{"version":1,"hooks":{"permissionRequest":[{"type":"command","command":"\#(hook) permissionRequest --agent copilot --wait \#(wait)","timeoutSec":\#(timeout),"matcher":"bash|write_bash|edit|create|apply_patch|str_replace_editor"}]}}"#
        case .antigravity:
            return #"{"ledge":{"PreToolUse":[{"matcher":"run_command|send_command_input|write_to_file|replace_file_content|multi_replace_file_content|edit_file|code_action|file_change","hooks":[{"type":"command","command":"\#(hook) PreToolUse --agent antigravity --wait \#(wait)","timeout":\#(timeout)}]}]}}"#
        case .grok:
            return #"{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"\#(hook) PreToolUse --agent grok --wait \#(wait)","timeout":\#(timeout),"failClosed":true}]}]}}"#
        case .claude:
            preconditionFailure("not a new agent")
        }
    }

    static func foreignConfig(_ agent: AgentKind) throws -> JSONValue {
        switch agent {
        case .codex:
            return try parseJSON(#"{"hooks":{"PermissionRequest":[{"hooks":[{"type":"command","command":"/other/hook"}]}]}}"#)
        case .copilot:
            return try parseJSON(#"{"version":1,"hooks":{"permissionRequest":[{"type":"command","command":"/other/hook"}]}}"#)
        case .antigravity:
            return try parseJSON(#"{"other":{"PreToolUse":[{"hooks":[{"type":"command","command":"/other/hook"}]}]}}"#)
        case .grok:
            return try parseJSON(#"{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"/other/hook"}]}]}}"#)
        case .claude:
            preconditionFailure("not a new agent")
        }
    }

    @Test(arguments: newAgents)
    func freshConfigIsExactlyThis(_ agent: AgentKind) throws {
        let p = try AgentHookPlanner.planned(agent, config: .object([:]), hook: Self.hookPath, holdSec: 50)
        let expected = try parseJSON(Self.expectedFreshJSON(agent))
        #expect(p.newSettings == expected)
        #expect(p.plan.alreadyInstalled == false)
        #expect(!p.plan.diff.isEmpty)
    }

    @Test(arguments: newAgents)
    func othersSurviveConnectThenDisconnect(_ agent: AgentKind) throws {
        let start = try Self.foreignConfig(agent)
        let connected = try AgentHookPlanner.planned(agent, config: start, hook: Self.hookPath, holdSec: 50)
        #expect(connected.newSettings != start)
        let disconnected = try AgentHookPlanner.uninstalled(agent, config: connected.newSettings, hook: Self.hookPath)
        #expect(disconnected.changed)
        #expect(disconnected.settings == start)

        let secondDisconnect = try AgentHookPlanner.uninstalled(agent, config: start, hook: Self.hookPath)
        #expect(!secondDisconnect.changed)
        #expect(secondDisconnect.settings == start)
    }

    @Test(arguments: newAgents)
    func connectingTwiceChangesNothing(_ agent: AgentKind) throws {
        let first = try AgentHookPlanner.planned(agent, config: .object([:]), hook: Self.hookPath, holdSec: 50)
        let second = try AgentHookPlanner.planned(agent, config: first.newSettings, hook: Self.hookPath, holdSec: 50)
        #expect(second.plan.alreadyInstalled)
        #expect(second.plan.changes.isEmpty)
        #expect(second.plan.diff.isEmpty)
        #expect(second.newSettings == first.newSettings)
    }

    @Test func codexUpgradePreservesApprovalAndOtherObservers() throws {
        let previous = try parseJSON(#"""
        {"hooks":{
            "PermissionRequest":[{"hooks":[{"type":"command","command":"\#(Self.hookPath) PermissionRequest --agent codex --wait 60","timeout":70}]}],
            "PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"/owner/check"}]}],
            "Stop":[{"hooks":[{"type":"command","command":"/owner/notify"}]}]
        }}
        """#)
        let upgrade = try AgentHookPlanner.planned(.codex, config: previous, hook: Self.hookPath, holdSec: 50)
        #expect(!upgrade.plan.alreadyInstalled)
        #expect(upgrade.plan.changes.compactMap(\.event).sorted() == Self.codexObservers.sorted())
        #expect(upgrade.newSettings["hooks"]?["PermissionRequest"] == previous["hooks"]?["PermissionRequest"])
        for event in ["PreToolUse", "Stop"] {
            #expect(upgrade.newSettings["hooks"]?[event]?[0] == previous["hooks"]?[event]?[0])
        }
        let uninstall = try AgentHookPlanner.uninstalled(.codex, config: upgrade.newSettings, hook: Self.hookPath)
        var expected = try #require(previous["hooks"]?.objectValue)
        expected["PermissionRequest"] = nil
        #expect(uninstall.settings == .object(["hooks": .object(expected)]))
    }

    @Test(arguments: newAgents)
    func aChangedHoldTimeUpdatesInPlace(_ agent: AgentKind) throws {
        let first = try AgentHookPlanner.planned(agent, config: .object([:]), hook: Self.hookPath, holdSec: 50)
        let second = try AgentHookPlanner.planned(agent, config: first.newSettings, hook: Self.hookPath, holdSec: 90)
        #expect(!second.plan.alreadyInstalled)
        #expect(second.newSettings == (try parseJSON(Self.expectedFreshJSON(agent, holdSec: 90))))

        switch agent {
        case .codex:
            let g = groups(second.newSettings, "PermissionRequest")
            #expect(g.count == 1)
            #expect(g[0]["hooks"]?.arrayValue?.count == 1)
            #expect(g[0]["hooks"]?[0]?["command"]?.stringValue?.contains("--wait 100") == true)
            #expect(g[0]["hooks"]?[0]?["timeout"]?.intValue == 110)
        case .copilot:
            let entries = groups(second.newSettings, "permissionRequest")
            #expect(entries.count == 1)
            #expect(entries[0]["command"]?.stringValue?.contains("--wait 100") == true)
            #expect(entries[0]["timeoutSec"]?.intValue == 110)
        case .antigravity:
            let g = second.newSettings["ledge"]?["PreToolUse"]?.arrayValue ?? []
            #expect(g.count == 1)
            #expect(g[0]["hooks"]?.arrayValue?.count == 1)
            #expect(g[0]["hooks"]?[0]?["command"]?.stringValue?.contains("--wait 100") == true)
            #expect(g[0]["hooks"]?[0]?["timeout"]?.intValue == 110)
        case .grok:
            let g = groups(second.newSettings, "PreToolUse")
            #expect(g.count == 1)
            #expect(g[0]["hooks"]?.arrayValue?.count == 1)
            #expect(g[0]["hooks"]?[0]?["command"]?.stringValue?.contains("--wait 100") == true)
            #expect(g[0]["hooks"]?[0]?["timeout"]?.intValue == 110)
        case .claude:
            break
        }
    }

    @Test(arguments: newAgents)
    func anInvalidConfigIsRefusedAndLeftAlone(_ agent: AgentKind) async throws {
        let home = try makeTempDir("ahp-invalid")
        let configURL = try AgentHookPlanner.configPath(agent, home: home, env: [:])
        try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = Data("not json".utf8)
        try original.write(to: configURL)

        let svc = InstallerService(
            settingsPath: home.appendingPathComponent(".claude/settings.json"),
            savedStatuslinePath: home.appendingPathComponent(".ledge/original-statusline.json"),
            shim: ShimPaths(hook: Self.hookPath, statusline: "/tmp/ledge-test/bin/ledge-statusline"),
            deployer: nil,
            clock: SystemClock(),
            agentHome: home
        )
        let params = try JSONEncoder().encode(ClaudeInstallParams(agent: agent))
        do {
            _ = try await svc.handle(action: "claude.install.preview", params: params)
            Issue.record("preview should refuse invalid JSON")
        } catch let e as LedgeError {
            #expect(e.code == .badRequest)
        }
        #expect(try Data(contentsOf: configURL) == original)
    }

    @Test(arguments: newAgents)
    func refusesRealAgentConfigWhileLedgeHomeIsSet(_ agent: AgentKind) throws {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        do {
            _ = try AgentHookPlanner.configPath(agent, home: home, env: ["LEDGE_HOME": "/tmp/x"])
            Issue.record("should refuse while LEDGE_HOME is set")
        } catch let e as LedgeError {
            #expect(e.code == .unavailable)
            #expect(e.message == "Refusing to touch real agent config while LEDGE_HOME is set")
        }

        if agent == .codex {
            let resolved = try AgentHookPlanner.configPath(agent, home: home, env: ["LEDGE_HOME": "/tmp/x", "CODEX_HOME": "/tmp/codex"])
            #expect(resolved.path == "/tmp/codex/hooks.json")
        }
        if agent == .copilot {
            let resolved = try AgentHookPlanner.configPath(agent, home: home, env: ["LEDGE_HOME": "/tmp/x", "COPILOT_HOME": "/tmp/copilot"])
            #expect(resolved.path == "/tmp/copilot/hooks/ledge.json")
        }
    }

    @Test func noParametersStillMeansClaude() async throws {
        let home = try makeTempDir("ahp-claude")
        let claudeSettings = home.appendingPathComponent(".claude/settings.json")
        let svc = InstallerService(
            settingsPath: claudeSettings,
            savedStatuslinePath: home.appendingPathComponent(".ledge/original-statusline.json"),
            shim: testShim,
            deployer: nil,
            clock: SystemClock(),
            agentHome: home
        )
        let data = try #require(try await svc.handle(action: "claude.install.preview", params: Data("{}".utf8)))
        let plan = try JSONDecoder().decode(InstallPlan.self, from: data)
        #expect(plan.settingsPath.hasSuffix("/.claude/settings.json"))
        #expect(plan.settingsPath.hasPrefix(home.path))
    }

    @Test(arguments: [
        #"~/.ledge/bin/ledge-hook PermissionRequest --agent codex --wait 60"#,
        #"$HOME/.ledge/bin/ledge-hook PermissionRequest --agent codex --wait 60"#,
        #"${HOME}/.ledge/bin/ledge-hook PermissionRequest --agent codex --wait 60"#,
        #"\"$HOME/.ledge/bin/ledge-hook\" PermissionRequest --agent codex --wait 60"#,
    ])
    func homeSpellingsUpdateInPlaceAndUninstall(_ command: String) throws {
        let absHook = "/Users/someone/.ledge/bin/ledge-hook"
        let start = try parseJSON(#"{"hooks":{"PermissionRequest":[{"hooks":[{"type":"command","command":"\#(command)","timeout":70}]}]}}"#)
        let updated = try AgentHookPlanner.planned(.codex, config: start, hook: absHook, holdSec: 50)
        #expect(groups(updated.newSettings, "PermissionRequest").count == 1)
        #expect(groups(updated.newSettings, "PermissionRequest")[0]["hooks"]?.arrayValue?.count == 1)
        #expect(groups(updated.newSettings, "PermissionRequest")[0]["hooks"]?[0]?["command"]?.stringValue == "\(absHook) PermissionRequest --agent codex --wait 60")

        let removed = try AgentHookPlanner.uninstalled(.codex, config: start, hook: absHook)
        #expect(removed.changed)
        #expect(removed.settings == .object([:]))
    }

    @Test func copilotMissingVersionIsNotAlreadyInstalled() throws {
        let cmd = "\(Self.hookPath) permissionRequest --agent copilot --wait 60"
        let matcher = "bash|write_bash|edit|create|apply_patch|str_replace_editor"
        let start = try parseJSON(#"{"hooks":{"permissionRequest":[{"type":"command","command":"\#(cmd)","timeoutSec":70,"matcher":"\#(matcher)"}]}}"#)
        let p = try AgentHookPlanner.planned(.copilot, config: start, hook: Self.hookPath, holdSec: 50)
        #expect(!p.plan.alreadyInstalled)
        #expect(p.newSettings["version"]?.intValue == 1)
    }

    @Test(arguments: newAgents)
    func hookPathWithSpacesIsQuotedIdempotentAndUninstallsCleanly(_ agent: AgentKind) throws {
        let spacedHook = "/Users/Jane Doe/.ledge/bin/ledge-hook"
        let start = try Self.foreignConfig(agent)
        let first = try AgentHookPlanner.planned(agent, config: start, hook: spacedHook, holdSec: 50)
        #expect(!first.plan.alreadyInstalled)

        let cmd: String?
        switch agent {
        case .codex: cmd = groups(first.newSettings, "PermissionRequest").last?["hooks"]?[0]?["command"]?.stringValue
        case .copilot: cmd = groups(first.newSettings, "permissionRequest").last?["command"]?.stringValue
        case .antigravity: cmd = first.newSettings["ledge"]?["PreToolUse"]?[0]?["hooks"]?[0]?["command"]?.stringValue
        case .grok: cmd = groups(first.newSettings, "PreToolUse").last?["hooks"]?[0]?["command"]?.stringValue
        case .claude: cmd = nil
        }
        let command = try #require(cmd)
        #expect(command.hasPrefix("'\(spacedHook)' ") || command.hasPrefix("\"\(spacedHook)\" "))

        let second = try AgentHookPlanner.planned(agent, config: first.newSettings, hook: spacedHook, holdSec: 50)
        #expect(second.plan.alreadyInstalled)
        #expect(second.plan.changes.isEmpty)
        #expect(second.newSettings == first.newSettings)

        let removed = try AgentHookPlanner.uninstalled(agent, config: first.newSettings, hook: spacedHook)
        #expect(removed.changed)
        #expect(removed.settings == start)
    }

    @Test(arguments: [AgentKind.grok, .codex])
    func reviewRestrictedHookMovesToUnconditionalGroup(_ agent: AgentKind) throws {
        let event = agent == .grok ? "PreToolUse" : "PermissionRequest"
        let fresh = try parseJSON(Self.expectedFreshJSON(agent))
        let group = try #require(fresh["hooks"]?[event]?[0])
        let entry = try #require(group["hooks"]?[0])
        let foreign = try parseJSON(#"{"type":"command","command":"owner-hook"}"#)
        let restricted: JSONValue = .object(["matcher": .string("Read"), "hooks": .array([foreign, entry])])
        let config: JSONValue = .object(["hooks": .object([event: .array([restricted])])])
        let plan = try AgentHookPlanner.planned(agent, config: config, hook: Self.hookPath, holdSec: 50)
        #expect(!plan.plan.alreadyInstalled)
        #expect(plan.newSettings["hooks"]?[event] == .array([
            .object(["matcher": .string("Read"), "hooks": .array([foreign])]), group
        ]))
    }

    @Test func reviewAntigravityKeepsOwnerEntriesInsideLedge() throws {
        let owner = try parseJSON(#"{"ledge":{"Stop":[{"custom":true}],"PreToolUse":[{"matcher":"read_file","hooks":[{"type":"command","command":"/owner/read"}]}]}}"#)
        let plan = try AgentHookPlanner.planned(.antigravity, config: owner, hook: Self.hookPath, holdSec: 50)
        #expect(plan.newSettings["ledge"]?["Stop"] == owner["ledge"]?["Stop"])
        #expect(plan.newSettings["ledge"]?["PreToolUse"]?[0] == owner["ledge"]?["PreToolUse"]?[0])
        var namespace = try #require(plan.newSettings["ledge"]?.objectValue)
        var groups = try #require(namespace["PreToolUse"]?.arrayValue)
        var installed = try #require(groups.last?.objectValue)
        let entry = try #require(installed["hooks"]?[0])
        let sibling = try parseJSON(#"{"type":"command","command":"/owner/second"}"#)
        installed["hooks"] = .array([entry, sibling])
        groups[groups.count - 1] = .object(installed)
        namespace["PreToolUse"] = .array(groups)
        let mixed = JSONValue.object(["ledge": .object(namespace)])
        let removed = try AgentHookPlanner.uninstalled(.antigravity, config: mixed, hook: Self.hookPath)
        #expect(removed.settings["ledge"]?["PreToolUse"]?[1]?["hooks"] == .array([sibling]))
        let result = try AgentHookPlanner.uninstalled(.antigravity, config: plan.newSettings, hook: Self.hookPath)
        #expect(result.settings == owner)
        #expect(try !AgentHookPlanner.uninstalled(.antigravity, config: owner, hook: Self.hookPath).changed)
    }

}

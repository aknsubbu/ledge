import Foundation
import Testing
import LedgeProto
@testable import LedgeClaude

let testShim = ShimPaths(hook: "~/.ledge/bin/ledge-hook", statusline: "~/.ledge/bin/ledge-statusline")

func parseJSON(_ s: String) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: Data(s.utf8))
}

func groups(_ v: JSONValue, _ event: String) -> [JSONValue] { v["hooks"]?[event]?.arrayValue ?? [] }

@Suite struct InstallPlannerTests {
    func planned(_ json: String, timeout: Int = 50) throws -> PlannedInstall {
        try InstallPlanner.planned(settings: parseJSON(json), shim: testShim, cfg: InstallConfig(approvalTimeoutSec: timeout))
    }

    @Test func testFreshFile() throws {
        let p = try planned("{}")
        let s = p.newSettings
        #expect(InstallPlanner.hookEvents.count == 9)
        for event in InstallPlanner.hookEvents {
            let g = groups(s, event)
            #expect(g.count == 1)
            let hook = try #require(g[0]["hooks"]?[0])
            #expect(hook["command"]?.stringValue == "~/.ledge/bin/ledge-hook \(event)")
            #expect(hook["type"]?.stringValue == "command")
            #expect(g[0]["matcher"] == nil)
            if event == "PermissionRequest" {
                #expect(hook["timeout"]?.intValue == 70)
                #expect(hook["async"] == nil)
            } else {
                #expect(hook["async"]?.boolValue == true)
            }
        }
        #expect(groups(s, "PostToolUse").count == 1 && groups(s, "PostToolUseFailure").count == 1)
        #expect(s["statusLine"]?["command"]?.stringValue == testShim.statusline)
        #expect(s["statusLine"]?["refreshInterval"]?.intValue == 5)
        #expect(p.plan.alreadyInstalled == false)
        #expect(p.plan.changes.filter { $0.kind == .addHook }.count == 9)
        #expect(p.plan.diff.contains("\"command\": \"~/.ledge/bin/ledge-hook PermissionRequest\"") && p.plan.diff.contains("\n-{}\n"))
    }

    @Test func testExistingPluginHooksPreserved() throws {
        let plugin = #"{"matcher":"Bash","hooks":[{"type":"command","command":"/plugins/x/pre.sh","timeout":5}]}"#
        let p = try planned(#"{"hooks":{"PreToolUse":[\#(plugin)]}}"#)
        let g = groups(p.newSettings, "PreToolUse")
        #expect(g.count == 2)
        #expect(g[0] == (try parseJSON(plugin)))
        #expect(g[1]["hooks"]?[0]?["command"]?.stringValue == "~/.ledge/bin/ledge-hook PreToolUse")
    }

    @Test func testExistingStatusLineKeepsPaddingAndRefresh() throws {
        let p = try planned(#"{"statusLine":{"type":"command","command":"~/.claude/sl.sh","padding":2,"refreshInterval":9}}"#)
        let sl = try #require(p.newSettings["statusLine"])
        #expect(sl["command"]?.stringValue == testShim.statusline)
        #expect(sl["padding"]?.intValue == 2)
        #expect(sl["refreshInterval"]?.intValue == 9)
        #expect(p.plan.changes.contains { $0.kind == .replaceStatusLine })
    }

    @Test func testStatusLineWithoutRefreshGetsFive() throws {
        let p = try planned(#"{"statusLine":{"type":"command","command":"~/.claude/sl.sh","padding":2}}"#)
        #expect(p.newSettings["statusLine"]?["refreshInterval"]?.intValue == 5)
        #expect(p.newSettings["statusLine"]?["padding"]?.intValue == 2)
    }

    @Test func customCommandsSurviveInstallAndUninstall() throws {
        let original = try parseJSON(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"~/.ledge/bin/ledge-hook-metrics Stop"},{"type":"command","command":"~/.ledge/bin/ledge-hook Stop && notify"}]}]},"statusLine":{"type":"command","command":"~/.ledge/bin/ledge-statusline-custom"}}"#)
        let installed = try InstallPlanner.planned(settings: original, shim: testShim, cfg: InstallConfig())
        #expect(groups(installed.newSettings, "Stop").first == groups(original, "Stop").first)
        let restored = try InstallPlanner.uninstalled(settings: installed.newSettings, shim: testShim, savedStatusLine: original["statusLine"])
        #expect(restored.settings == original)
        #expect(try !InstallPlanner.uninstalled(settings: original, shim: testShim, savedStatusLine: nil).changed)
    }

    @Test(arguments: [
        #"$HOME/.ledge/bin/ledge-hook Stop"#,
        #"${HOME}/.ledge/bin/ledge-hook Stop"#,
        #"\"$HOME/.ledge/bin/ledge-hook\" Stop"#,
        #"~/.ledge/bin/ledge-hook   Stop"#,
    ])
    func otherSpellingsOfOurHookAreUpdatedNotDuplicated(_ spelling: String) throws {
        let p = try planned(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"\#(spelling)"}]}]}}"#)
        let stop = groups(p.newSettings, "Stop")
        #expect(stop.count == 1)
        #expect(stop.first?["hooks"]?[0]?["command"]?.stringValue == "~/.ledge/bin/ledge-hook Stop")
    }

    @Test func uninstallForAnotherHomeRemovesHomeRelativeEntries() throws {
        let other = ShimPaths(hook: "/Users/someone-else/.ledge/bin/ledge-hook",
                              statusline: "/Users/someone-else/.ledge/bin/ledge-statusline")
        let installed = try planned("{}")
        let result = try InstallPlanner.uninstalled(settings: installed.newSettings, shim: other, savedStatusLine: nil)
        #expect(result.settings["hooks"] == nil)
        #expect(result.settings["statusLine"] == nil)
    }

    @Test(arguments: [
        "~/.ledge/bin/ledge-statusline | cat",
        "$HOME/.ledge/bin/ledge-statusline --wide",
        "echo x; ~/.ledge/bin/ledge-statusline",
    ])
    func aCommandThatAlreadyRunsOurStatuslineIsLeftAlone(_ command: String) throws {
        #expect(InstallPlanner.runsStatusline(command, shim: testShim))
        let p = try planned(#"{"statusLine":{"type":"command","command":"\#(command)"}}"#)
        #expect(p.newSettings["statusLine"]?["command"]?.stringValue == command)
    }

    @Test func anotherProgramWithASimilarNameIsNotOurStatusline() {
        #expect(!InstallPlanner.runsStatusline("~/.ledge/bin/ledge-statusline-custom", shim: testShim))
    }

    @Test func testIdempotent() throws {
        let first = try planned(#"{"statusLine":{"type":"command","command":"x.sh"}}"#)
        let again = try InstallPlanner.planned(settings: first.newSettings, shim: testShim, cfg: InstallConfig())
        #expect(again.plan.changes.isEmpty)
        #expect(again.plan.diff.isEmpty)
        #expect(again.plan.alreadyInstalled)
        #expect(again.newSettings == first.newSettings)
    }

    @Test func testStaleTimeoutUpdatedInPlace() throws {
        let first = try planned("{}", timeout: 50)
        let second = try InstallPlanner.planned(settings: first.newSettings, shim: testShim, cfg: InstallConfig(approvalTimeoutSec: 90))
        #expect(second.plan.changes.count == 1)
        #expect(second.plan.changes[0].event == "PermissionRequest")
        #expect(second.plan.changes[0].detail.hasPrefix("Update"))
        let g = groups(second.newSettings, "PermissionRequest")
        #expect(g.count == 1)
        #expect(g[0]["hooks"]?[0]?["timeout"]?.intValue == 110)
    }

    @Test func testUnrelatedKeysUntouched() throws {
        let src = #"{"env":{"A":"1"},"permissions":{"allow":["Bash(ls)"]},"model":"opus","futureKey":{"x":[1,2.5,null,true]}}"#
        let p = try planned(src)
        let original = try parseJSON(src).objectValue!
        for (k, v) in original { #expect(p.newSettings[k] == v) }
    }

    @Test func testDisableAllHooksWarning() throws {
        #expect(try planned(#"{"disableAllHooks":true}"#).plan.warnings.contains("disableAllHooks is true; Ledge hooks will not run"))
        #expect(try planned(#"{"disableAllHooks":false}"#).plan.warnings.isEmpty)
    }

    @Test func testUnsupportedStatusLineTypeWarnsAndUnchanged() throws {
        let sl = #"{"type":"static","text":"hi"}"#
        let p = try planned(#"{"statusLine":\#(sl)}"#)
        #expect(p.newSettings["statusLine"] == (try parseJSON(sl)))
        #expect(p.plan.warnings.contains("statusLine type static is not supported; usage metrics unavailable"))
        #expect(!p.plan.changes.contains { $0.kind == .replaceStatusLine })
    }

    @Test func testOtherPermissionRequestHookWarning() throws {
        let p = try planned(#"{"hooks":{"PermissionRequest":[{"hooks":[{"type":"command","command":"/other/hook"}]}]}}"#)
        #expect(p.plan.warnings.contains("Another PermissionRequest hook is configured; decision order is undefined"))
        #expect(groups(p.newSettings, "PermissionRequest").count == 2)
        #expect(try planned("{}").plan.warnings.isEmpty)
    }

    @Test func testNonObjectThrows() throws {
        #expect(throws: PlanError.notAnObject) {
            try InstallPlanner.plan(settings: .array([]), shim: testShim, cfg: InstallConfig())
        }
        #expect(throws: PlanError.self) { try planned(#"{"hooks":[]}"#) }
        #expect(throws: PlanError.self) { try planned(#"{"hooks":{"Stop":{}}}"#) }
    }

    @Test func testDiffIsUnifiedAndContextual() {
        let d = InstallPlanner.unifiedDiff(old: "a\nb\nc\nd\ne\nf\ng\nh", new: "a\nb\nc\nX\ne\nf\ng\nh")
        #expect(d.contains("@@ -1,7 +1,7 @@"))
        #expect(d.contains("-d\n+X\n"))
        #expect(InstallPlanner.unifiedDiff(old: "same", new: "same").isEmpty)
    }
}

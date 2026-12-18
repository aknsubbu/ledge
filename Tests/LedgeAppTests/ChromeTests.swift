import AppKit
import LedgeCore
import LedgeProto
import Testing
@testable import LedgeApp

struct ChromeTests {
    @Test func namedSidecarAndMainFallback() {
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let sidecar = CGRect(x: -1259, y: 522, width: 1259, height: 918)
        let screens = [
            ScreenInfo(id: 1, name: "Main", frame: main, visibleFrame: main, isMain: true),
            ScreenInfo(id: 2, name: "Sidecar Display (AirPlay)", frame: sidecar, visibleFrame: sidecar, isMain: false),
        ]
        #expect(WindowPlacer.target("Sidecar Display (AirPlay)", screens: screens)?.frame == sidecar)
        #expect(WindowPlacer.target("Sidecar Display (AirPlay)", screens: Array(screens.prefix(1)))?.id == 1)
        #expect(WindowPlacer.target(nil, screens: screens)?.id == 1)
    }

    @Test func frameClamping() {
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let screens = [main, left]
        let partial = CGRect(x: -2500, y: 100, width: 800, height: 600)
        #expect(left.contains(clampFrame(partial, to: screens)))
        let absent = CGRect(x: 5000, y: 4000, width: 800, height: 600)
        #expect(clampFrame(absent, to: screens) == CGRect(x: 320, y: 150, width: 800, height: 600))
        #expect(clampFrame(CGRect(x: -900, y: 0, width: 4000, height: 4000), to: [main]) == main)
        let straddles = CGRect(x: -300, y: 100, width: 800, height: 600)
        #expect(clampFrame(straddles, to: screens) == straddles)
    }

    @Test func menuUsageExpiresAndCountsWaiting() {
        let now = Date(timeIntervalSince1970: 100)
        let usage = UsageSlice(fiveHour: UsageWindow(usedPct: 38.4, resetsAt: 101), source: .statusline)
        let slice = ClaudeSlice(sessions: [session(.needsYou)], approvals: [])
        #expect(menuTitle(usage: usage, claude: nil, now: now) == "38%")
        #expect(menuTitle(usage: usage, claude: slice, now: now) == "38% · 1 waiting")
        #expect(menuTitle(usage: usage, claude: nil, now: now.addingTimeInterval(1)) == "—")
        #expect(menuTitle(usage: nil, claude: slice, now: now) == "— · 1 waiting")
        #expect(!QuitPolicy.needsConfirmation(pendingApprovals: 0))
        #expect(QuitPolicy.needsConfirmation(pendingApprovals: 2))
    }

    @Test func notificationsUseProjectAndTrackTransitions() {
        let now = Date(timeIntervalSince1970: 100)
        let ready = ClaudeSlice(sessions: [session(.idle)], approvals: [])
        let needsYou = ClaudeSlice(sessions: [session(.needsYou)], approvals: [])
        var transitions = NotificationTransitions()
        #expect(transitions.approvals(ready, enabled: true, now: now).isEmpty)
        #expect(transitions.approvals(needsYou, enabled: false, now: now).isEmpty)
        #expect(transitions.approvals(needsYou, enabled: true, now: now).isEmpty)
        _ = transitions.approvals(ready, enabled: true, now: now)
        #expect(transitions.approvals(needsYou, enabled: true, now: now) == ["project"])
        _ = transitions.approvals(ready, enabled: true, now: now)
        #expect(transitions.approvals(needsYou, enabled: true, now: now.addingTimeInterval(29)).isEmpty)
        _ = transitions.approvals(ready, enabled: true, now: now)
        #expect(transitions.approvals(needsYou, enabled: true, now: now.addingTimeInterval(31)) == ["project"])
        let content = NotificationContent.make(project: "project")
        #expect(content.body == "project")
        #expect(content.userInfo.isEmpty)
        #expect(!content.title.contains("SENTINEL"))
        let onStart = transitions.timer(TimerSlice(durationSec: 5, state: .running))
        let onFinish = transitions.timer(TimerSlice(durationSec: 5, state: .done))
        let repeated = transitions.timer(TimerSlice(durationSec: 5, state: .done))
        #expect(!onStart)
        #expect(onFinish)
        #expect(!repeated)
    }

    @Test @MainActor func reviewNativeAlertsNameEachAgentOnce() {
        var titles: [String] = []
        let controller = NotificationController(post: { title, _ in titles.append(title) })
        let empty = ClaudeSlice(sessions: [], approvals: [])
        controller.apply(claude: empty, enabled: true, windowIsKey: false)
        func request(_ id: String, _ agent: AgentKind?) -> Approval {
            Approval(id: id, sessionId: "shared", tool: "test", summary: "test", cwd: "/tmp/project",
                     createdAt: 1, deadlineAt: 51, state: .pending, agent: agent)
        }
        var codex = session(.needsYou)
        codex.id = "shared"
        codex.agent = .codex
        let slice = ClaudeSlice(sessions: [session(.needsYou), codex], approvals: [
            request("a", .grok), request("b", .grok), request("c", .codex),
            request("d", .antigravity), request("e", .copilot), request("f", nil), request("g", .claude)
        ])
        controller.apply(claude: slice, enabled: true, windowIsKey: false)
        controller.apply(claude: slice, enabled: true, windowIsKey: false)
        #expect(titles.sorted() == ["Claude needs you", "Grok needs you", "Grok needs you",
                                    "Codex needs you", "Antigravity needs you", "Copilot needs you"].sorted())
    }

    @Test func hotkeySpec() {
        #expect(HotKeySpec.parse("alt+space") == .fallback)
        #expect(HotKeySpec.parse("⌥Space") == HotKeySpec(keyCode: 49, carbonModifiers: 0x0800))
        #expect(HotKeySpec.parse("⌃⌘K") == HotKeySpec(keyCode: 40, carbonModifiers: 0x1100))
        #expect(HotKeySpec.parse("nonsense") == nil)
    }

    @Test @MainActor func networkLaunchAndSwitchingModeUseFixtureWindow() {
        var shows = 0
        var hides = 0
        var policy: NSApplication.ActivationPolicy?
        let controller = UIModeController(show: { shows += 1 }, hide: { hides += 1 }, setPolicy: { policy = $0 })
        controller.apply(SettingsSlice(ui: SettingsUI(mode: .network)))
        #expect(shows == 0)
        #expect(policy == .accessory)
        controller.apply(SettingsSlice(ui: SettingsUI(mode: .both)))
        #expect(shows == 1)
        #expect(policy == .regular)
        controller.apply(SettingsSlice(hideDockIcon: true, ui: SettingsUI(mode: .both)))
        #expect(shows == 1)
        #expect(policy == .accessory)
        controller.apply(SettingsSlice(ui: SettingsUI(mode: .network)))
        #expect(hides == 2)
    }

    @Test @MainActor func loginItemUsesFixture() throws {
        var enabled = false
        var calls: [Bool] = []
        let login = LoginItemController(isEnabled: { enabled }, register: { enabled = true; calls.append(true) },
                                        unregister: { enabled = false; calls.append(false) })
        try login.apply(true)
        try login.apply(true)
        try login.apply(false)
        #expect(calls == [true, false])
    }

    private func session(_ status: SessionStatus) -> Session {
        Session(id: "fixture", terminal: .unknown, canInject: false, cwd: "/fixture/project", project: "project",
                startedAt: 0, lastEventAt: 0, status: status, activity: "SENTINEL")
    }
}

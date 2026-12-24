import Foundation
import LedgeProto
import UserNotifications
import Testing
@testable import LedgeApp

struct ChromeTests {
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
        controller.apply(claude: empty, enabled: true)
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
        controller.apply(claude: slice, enabled: true)
        controller.apply(claude: slice, enabled: true)
        #expect(titles.sorted() == ["Claude needs you", "Grok needs you", "Grok needs you",
                                    "Codex needs you", "Antigravity needs you", "Copilot needs you"].sorted())
    }

    @Test func windowOpensAtLaunchUnlessSomethingIsPaired() {
        let ipad = LanDevice(id: "a", name: "iPad", scope: .control, pairedAt: 1)
        #expect(HostPolicy.opensWindowAtLaunch(status: .ok, lan: LanSlice(enabled: false, devices: [])) == true)
        #expect(HostPolicy.opensWindowAtLaunch(status: .ok, lan: LanSlice(enabled: true, devices: [ipad])) == false)
        #expect(HostPolicy.opensWindowAtLaunch(status: .error, lan: nil) == true)
        #expect(HostPolicy.opensWindowAtLaunch(status: .loading, lan: nil) == nil)
        // No network at login: wait, rather than open over a user who has paired an iPad.
        #expect(HostPolicy.opensWindowAtLaunch(status: .unavailable, lan: nil) == nil)
    }

    @Test func pairingTurnsAccessOn() {
        #expect(HostPolicy.modeForPairing(.window) == .network)
        #expect(HostPolicy.modeForPairing(.both) == .both)
    }

    @Test func turningAccessOffAsksWhenDevicesArePaired() {
        let ipad = LanDevice(id: "a", name: "iPad", scope: .control, pairedAt: 1)
        #expect(HostPolicy.turningOffNeedsConfirmation(LanSlice(enabled: true, devices: [ipad])))
        #expect(!HostPolicy.turningOffNeedsConfirmation(LanSlice(enabled: true, devices: [])))
    }

    @Test func notificationsShowWhileLedgeIsInFront() {
        let willPresent = NSSelectorFromString("userNotificationCenter:willPresentNotification:withCompletionHandler:")
        #expect(ForegroundPresenter().responds(to: willPresent))
        #expect(ForegroundPresenter.options == [.banner, .list])
    }

    @Test func theMacWindowAsksForTheSettingsView() {
        #expect(HostPolicy.windowURL(port: 47821, token: "t")?.absoluteString == "http://127.0.0.1:47821/?view=host#token=t")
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

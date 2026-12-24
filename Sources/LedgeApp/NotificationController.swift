import Foundation
import LedgeProto
import UserNotifications

struct NotificationThrottle {
    private var sent: [String: Date] = [:]

    mutating func shouldNotify(sessionId: String, now: Date) -> Bool {
        sent = sent.filter { now.timeIntervalSince($0.value) < 30 }
        guard sent[sessionId] == nil else { return false }
        sent[sessionId] = now
        return true
    }
}

enum NotificationContent {
    static func make(project: String) -> (title: String, body: String, userInfo: [String: String]) {
        ("Claude needs you", project, [:])
    }
}

struct NotificationTransitions {
    private var waiting: Set<String> = []
    private var timerDone: Bool?
    private var initializedClaude = false
    private var throttle = NotificationThrottle()

    mutating func approvals(_ claude: ClaudeSlice, enabled: Bool, now: Date) -> [String] {
        let previous = waiting
        let initialized = initializedClaude
        // Codex requests already notify through newAgentApprovals, including parallel requests.
        let sessions = claude.sessions.filter { $0.status == .needsYou && ($0.agent ?? .claude) == .claude }
        waiting = Set(sessions.map(\.id))
        initializedClaude = true
        guard initialized, enabled else { return [] }
        return sessions.compactMap { session in
            guard !previous.contains(session.id), throttle.shouldNotify(sessionId: session.id, now: now) else { return nil }
            return session.project
        }
    }

    private var pendingAgentIDs: Set<String> = []

    mutating func newAgentApprovals(_ slice: ClaudeSlice, enabled: Bool) -> [Approval] {
        let pending = slice.approvals.filter { $0.state == .pending && ($0.agent ?? .claude) != .claude }
        let previous = pendingAgentIDs
        pendingAgentIDs = Set(pending.map(\.id))
        return enabled ? pending.filter { !previous.contains($0.id) } : []
    }

    mutating func timer(_ timer: TimerSlice) -> Bool {
        let previous = timerDone
        timerDone = timer.state == .done
        return previous == false && timerDone == true
    }
}

/// macOS shows nothing for the app in front unless it asks to.
final class ForegroundPresenter: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static var options: UNNotificationPresentationOptions { [.banner, .list] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        completionHandler(Self.options)
    }
}

@MainActor
final class NotificationController {
    private let presenter = ForegroundPresenter()
    private var transitions = NotificationTransitions()

    private let post: (String, String) -> Void

    init(post: @escaping (String, String) -> Void = NotificationController.postNotification) {
        self.post = post
    }

    func apply(claude: ClaudeSlice, enabled: Bool) {
        for approval in transitions.newAgentApprovals(claude, enabled: enabled) {
            guard let agent = approval.agent else { continue }
            post("\(agent.rawValue.capitalized) needs you", (approval.cwd as NSString).lastPathComponent)
        }
        for project in transitions.approvals(claude, enabled: enabled, now: Date()) {
            let content = NotificationContent.make(project: project)
            post(content.title, content.body)
        }
    }

    func apply(timer: TimerSlice, enabled: Bool) {
        if transitions.timer(timer), enabled { post("Timer finished", "") }
    }

    func requestAuthorization() {
        let center = UNUserNotificationCenter.current()
        center.delegate = presenter
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    nonisolated private static func postNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

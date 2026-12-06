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
        let sessions = claude.sessions.filter { $0.status == .needsYou }
        waiting = Set(sessions.map(\.id))
        initializedClaude = true
        guard initialized, enabled else { return [] }
        return sessions.compactMap { session in
            guard !previous.contains(session.id), throttle.shouldNotify(sessionId: session.id, now: now) else { return nil }
            return session.project
        }
    }

    mutating func timer(_ timer: TimerSlice) -> Bool {
        let previous = timerDone
        timerDone = timer.state == .done
        return previous == false && timerDone == true
    }
}

@MainActor
final class NotificationController {
    private var transitions = NotificationTransitions()

    func apply(claude: ClaudeSlice, enabled: Bool, windowIsKey: Bool) {
        for project in transitions.approvals(claude, enabled: enabled && !windowIsKey, now: Date()) {
            let content = NotificationContent.make(project: project)
            post(title: content.title, body: content.body)
        }
    }

    func apply(timer: TimerSlice, enabled: Bool) {
        if transitions.timer(timer), enabled { post(title: "Timer finished", body: "") }
    }

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

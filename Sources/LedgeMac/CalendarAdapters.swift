import AppKit
import EventKit
import Foundation
import LedgeCore

/// `id` is the raw EventKit `eventIdentifier`; the service composes the slice id with `CalendarEventID.make`.
public struct CalEvent: Sendable, Equatable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var allDay: Bool
    public var url: URL?
    public var location: String?
    public var notes: String?
    public var declined: Bool
    public init(id: String, title: String, start: Date, end: Date, allDay: Bool, url: URL? = nil, location: String? = nil,
                notes: String? = nil, declined: Bool = false) {
        self.id = id; self.title = title; self.start = start; self.end = end; self.allDay = allDay
        self.url = url; self.location = location; self.notes = notes; self.declined = declined
    }
}

public struct CalReminder: Sendable, Equatable {
    public var id: String
    public var title: String
    public var due: Date?
    public var completed: Bool
    public var completedAt: Date?
    public init(id: String, title: String, due: Date? = nil, completed: Bool = false, completedAt: Date? = nil) {
        self.id = id; self.title = title; self.due = due; self.completed = completed; self.completedAt = completedAt
    }
}

/// `.restricted` maps to `.denied`.
public enum CalAuth: Sendable { case notDetermined, denied, granted }

public struct CalAuthState: Sendable, Equatable {
    public var events: CalAuth
    public var reminders: CalAuth
    public init(events: CalAuth, reminders: CalAuth) { self.events = events; self.reminders = reminders }
}

public protocol EventStoreAdapter: Sendable {
    func authorization() -> CalAuthState
    func requestAccess() async -> CalAuthState                      // requestFullAccessToEvents / requestFullAccessToReminders
    func events(from: Date, to: Date) async throws -> [CalEvent]    // recurring instances expanded by EventKit
    /// Every incomplete reminder with due < dueBefore (nil due excluded) plus completed ones with completedAt >= dueBefore - 26 h;
    /// the service re-filters to the local day.
    func reminders(dueBefore: Date) async throws -> [CalReminder]
    func setReminderCompleted(id: String, done: Bool) async throws
    var changes: AsyncStream<Void> { get }                          // EKEventStoreChanged
}

public protocol URLOpening: Sendable { func open(_ url: URL) async -> Bool }

struct WorkspaceURLOpener: URLOpening {
    func open(_ url: URL) async -> Bool { NSWorkspace.shared.open(url) }
}

/// Real EventKit. One long-lived `EKEventStore`; EventKit objects never leave this file (they are not Sendable).
public final class EventKitStoreAdapter: EventStoreAdapter, @unchecked Sendable {
    private let store = EKEventStore()
    private let calendar: Calendar
    private let queue = DispatchQueue(label: "ledge.calendar.eventkit", qos: .utility)

    public init(calendar: Calendar = .current) { self.calendar = calendar }

    private static func map(_ s: EKAuthorizationStatus) -> CalAuth {
        switch s {
        case .fullAccess: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied   // denied, restricted, writeOnly (cannot read)
        }
    }

    public func authorization() -> CalAuthState {
        CalAuthState(events: Self.map(EKEventStore.authorizationStatus(for: .event)),
                     reminders: Self.map(EKEventStore.authorizationStatus(for: .reminder)))
    }

    public func requestAccess() async -> CalAuthState {
        _ = try? await store.requestFullAccessToEvents()
        _ = try? await store.requestFullAccessToReminders()
        return authorization()
    }

    public func events(from: Date, to: Date) async throws -> [CalEvent] {
        await withCheckedContinuation { cont in
            queue.async {
                let predicate = self.store.predicateForEvents(withStart: from, end: to, calendars: nil)
                let mapped = self.store.events(matching: predicate).map { e in
                    CalEvent(id: e.eventIdentifier ?? e.calendarItemIdentifier,
                             title: e.title ?? "(No title)", start: e.startDate, end: e.endDate, allDay: e.isAllDay,
                             url: e.url, location: e.location, notes: e.notes,
                             declined: e.attendees?.first(where: { $0.isCurrentUser })?.participantStatus == .declined)
                }
                cont.resume(returning: mapped)
            }
        }
    }

    public func reminders(dueBefore: Date) async throws -> [CalReminder] {
        let incomplete = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: dueBefore, calendars: nil)
        let completed = store.predicateForCompletedReminders(withCompletionDateStarting: dueBefore.addingTimeInterval(-26 * 3600),
                                                             ending: nil, calendars: nil)
        let cal = calendar
        let open = await fetch(incomplete, calendar: cal).filter { $0.due != nil }
        let done = await fetch(completed, calendar: cal)
        return open + done
    }

    private func fetch(_ predicate: NSPredicate, calendar: Calendar) async -> [CalReminder] {
        await withCheckedContinuation { cont in
            store.fetchReminders(matching: predicate) { items in
                // Convert inside the callback: EKReminder is not Sendable.
                cont.resume(returning: (items ?? []).map { r in
                    let comps = r.dueDateComponents
                    return CalReminder(id: r.calendarItemIdentifier, title: r.title ?? "(No title)",
                                       due: comps.flatMap { ($0.calendar ?? calendar).date(from: $0) },
                                       completed: r.isCompleted, completedAt: r.completionDate)
                })
            }
        }
    }

    public func setReminderCompleted(id: String, done: Bool) async throws {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw LedgeError(code: .notFound, message: "Reminder not found")
        }
        reminder.isCompleted = done
        try store.save(reminder, commit: true)
    }

    public var changes: AsyncStream<Void> {
        let store = self.store
        return AsyncStream { cont in
            let token = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: nil) { _ in cont.yield() }
            cont.onTermination = { _ in NotificationCenter.default.removeObserver(token) }
        }
    }
}

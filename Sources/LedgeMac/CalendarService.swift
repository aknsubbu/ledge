import AppKit
import Foundation
import LedgeCore
import LedgeProto

/// Publishes the `calendar` and `reminders` slices (they degrade independently) and handles
/// `calendar.join` / `reminders.toggle`. Never prompts for access; `unavailable "Grant access"` is the UI's cue
/// to call `permissions.request`.
public final class CalendarService: LedgeService {
    public let name = "calendar"
    private let engine: CalendarEngine

    public convenience init() {
        self.init(store: EventKitStoreAdapter(), opener: WorkspaceURLOpener(), clock: SystemClock(), calendar: .current,
                  activations: Self.appActivations())
    }

    public init(store: EventStoreAdapter, opener: URLOpening, clock: LedgeClock, calendar: Calendar = .current, activations: AsyncStream<Void>) {
        engine = CalendarEngine(store: store, opener: opener, clock: clock, calendar: calendar, activations: activations)
    }

    public func start(hub: Hub) async { await engine.start(hub: hub) }
    public func stop() async { await engine.stop() }
    public func handle(action: String, params: Data) async throws -> Data? { try await engine.handle(action: action, params: params) }

    private static func appActivations() -> AsyncStream<Void> {
        AsyncStream { cont in
            let token = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
                cont.yield()
            }
            cont.onTermination = { _ in NotificationCenter.default.removeObserver(token) }
        }
    }
}

/// Pure slice computation (no I/O), so every rule is deterministic under an injected clock and calendar.
enum CalendarRules {
    static let lookahead: TimeInterval = 12 * 3600

    static func dayRange(now: Date, calendar: Calendar) -> (start: Date, end: Date) {
        let start = calendar.startOfDay(for: now)
        return (start, calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 3600))
    }

    /// The end of tomorrow, which is always further off than `lookahead`.
    static func fetchEnd(now: Date, calendar: Calendar) -> Date {
        dayRange(now: dayRange(now: now, calendar: calendar).end, calendar: calendar).end
    }

    static func slice(events: [CalEvent], now: Date, calendar: Calendar) -> CalendarSlice {
        let day = dayRange(now: now, calendar: calendar)
        let live = events.filter { !$0.declined }
        func on(_ day: (start: Date, end: Date)) -> [CalEvent] {
            live
                .filter { $0.start < day.end && ($0.end > day.start || $0.start >= day.start) }
                .sorted { a, b in
                    if a.allDay != b.allDay { return a.allDay }
                    if a.start != b.start { return a.start < b.start }
                    return a.title < b.title
                }
        }
        let horizon = now.addingTimeInterval(lookahead)
        let next = live
            .filter { !$0.allDay && $0.end > now && $0.start <= horizon }
            .min { a, b in a.start != b.start ? a.start < b.start : a.title < b.title }
        return CalendarSlice(next: next.map(dto), today: on(day).map(dto),
                             tomorrow: on(dayRange(now: day.end, calendar: calendar)).map(dto))
    }

    static func dto(_ e: CalEvent) -> CalendarEvent {
        CalendarEvent(id: sliceID(e), title: e.title, start: Int(e.start.timeIntervalSince1970), end: Int(e.end.timeIntervalSince1970),
                      allDay: e.allDay, joinUrl: JoinURLExtractor.extract(url: e.url, location: e.location, notes: e.notes)?.absoluteString)
    }

    static func sliceID(_ e: CalEvent) -> String { CalendarEventID.make(identifier: e.id, start: e.start) }

    /// Incomplete with due before the end of today (overdue included), plus completed whose due or completedAt is today.
    static func todaysReminders(_ all: [CalReminder], now: Date, calendar: Calendar) -> [CalReminder] {
        let day = dayRange(now: now, calendar: calendar)
        func today(_ d: Date?) -> Bool { d.map { $0 >= day.start && $0 < day.end } ?? false }
        let kept = all.filter { r in
            r.completed ? (today(r.due) || today(r.completedAt)) : (r.due.map { $0 < day.end } ?? false)
        }
        return kept.sorted { a, b in
            if a.completed != b.completed { return !a.completed }
            switch (a.due, b.due) {
            case let (x?, y?) where x != y: return x < y
            case (nil, _?): return false
            case (_?, nil): return true
            default: return a.title < b.title
            }
        }
    }

    static func slice(reminders: [CalReminder]) -> RemindersSlice {
        RemindersSlice(openCount: reminders.filter { !$0.completed }.count,
                       today: reminders.map { ReminderItem(id: $0.id, title: $0.title, done: $0.completed, due: $0.due.map { Int($0.timeIntervalSince1970) }) })
    }
}

private actor CalendarEngine {
    private let store: EventStoreAdapter
    private let opener: URLOpening
    private let clock: LedgeClock
    private let calendar: Calendar
    private let activations: AsyncStream<Void>

    private var hub: Hub?
    private var tasks: [Task<Void, Never>] = []
    private var running = false
    private var seq = 0                       // newest refresh/republish wins; older in-flight results are dropped
    private var events: [String: CalEvent] = [:]   // by slice id, for calendar.join
    private var reminders: [CalReminder] = []      // already filtered to today, for reminders.toggle

    init(store: EventStoreAdapter, opener: URLOpening, clock: LedgeClock, calendar: Calendar, activations: AsyncStream<Void>) {
        self.store = store; self.opener = opener; self.clock = clock; self.calendar = calendar; self.activations = activations
    }

    func start(hub: Hub) async {
        guard !running else { return }
        running = true
        self.hub = hub
        await hub.publish("calendar", status: .loading, message: nil, data: Optional<CalendarSlice>.none)
        await hub.publish("reminders", status: .loading, message: nil, data: Optional<RemindersSlice>.none)
        let store = self.store, clock = self.clock, activations = self.activations
        tasks = [
            Task { [weak self] in
                await self?.refresh()
                while !Task.isCancelled {
                    do { try await clock.sleep(for: .seconds(60)) } catch { return }
                    await self?.refresh()
                }
            },
            Task { [weak self] in for await _ in store.changes { await self?.refresh() } },
            Task { [weak self] in for await _ in activations { await self?.refresh() } },
        ]
    }

    func stop() {
        running = false
        for t in tasks { t.cancel() }
        tasks = []
    }

    func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "calendar.join":
            let p = try decode(CalendarJoinParams.self, params)
            guard let event = events[p.eventId] else { throw LedgeError(code: .notFound, message: "Event not found") }
            guard let url = JoinURLExtractor.extract(url: event.url, location: event.location, notes: event.notes) else {
                throw LedgeError(code: .invalidState, message: "Event has no join link")
            }
            guard await opener.open(url) else { throw LedgeError(code: .internal, message: "Could not open the join link") }
            return Data("{}".utf8)
        case "reminders.toggle":
            let p = try decode(RemindersToggleParams.self, params)
            guard reminders.contains(where: { $0.id == p.id }) else { throw LedgeError(code: .notFound, message: "Reminder not found") }
            do {
                try await store.setReminderCompleted(id: p.id, done: p.done)
            } catch let e as LedgeError {
                throw e
            } catch {
                throw LedgeError(code: .internal, message: "Could not update the reminder")
            }
            // Re-find: a refresh may have replaced the list while the store call was in flight.
            if let i = reminders.firstIndex(where: { $0.id == p.id }) {
                reminders[i].completed = p.done
                reminders[i].completedAt = p.done ? clock.now() : nil
            }
            seq += 1
            await hub?.publish("reminders", status: .ok, message: nil, data: CalendarRules.slice(reminders: reminders))
            return Data("{}".utf8)
        case "permissions.request":
            // Observer only: re-query authorization, and return nil so the permissions service still gets the request.
            if let kind = try? JSONDecoder().decode(PermissionKind.self, from: params), kind.kind == "calendars" || kind.kind == "reminders" {
                Task { await self.refresh() }
            }
            return nil
        default:
            return nil
        }
    }

    private struct PermissionKind: Decodable { var kind: String }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
    }

    // MARK: refresh

    private enum Outcome<T> { case ok(T), unavailable(String), denied(String), error(String) }

    private func refresh() async {
        guard running, let hub else { return }
        seq += 1
        let mine = seq
        let now = clock.now()
        let auth = store.authorization()

        let calOutcome = await load(auth.events, "Calendars") { () -> ([CalEvent], CalendarSlice) in
            let day = CalendarRules.dayRange(now: now, calendar: self.calendar)
            let fetched = try await self.store.events(from: day.start, to: CalendarRules.fetchEnd(now: now, calendar: self.calendar))
            return (fetched, CalendarRules.slice(events: fetched, now: now, calendar: self.calendar))
        }
        let remOutcome = await load(auth.reminders, "Reminders") { () -> ([CalReminder], RemindersSlice) in
            let day = CalendarRules.dayRange(now: now, calendar: self.calendar)
            let list = CalendarRules.todaysReminders(try await self.store.reminders(dueBefore: day.end), now: now, calendar: self.calendar)
            return (list, CalendarRules.slice(reminders: list))
        }

        guard running, mine == seq else { return }   // superseded (or stopped) while reading the store
        switch calOutcome {
        case .ok(let (fetched, slice)):
            events = Dictionary(fetched.map { (CalendarRules.sliceID($0), $0) }, uniquingKeysWith: { a, _ in a })
            await hub.publish("calendar", status: .ok, message: nil, data: slice)
        case .unavailable(let m): events = [:]; await hub.publish("calendar", status: .unavailable, message: m, data: Optional<CalendarSlice>.none)
        case .denied(let m): events = [:]; await hub.publish("calendar", status: .denied, message: m, data: Optional<CalendarSlice>.none)
        case .error(let m): await hub.publish("calendar", status: .error, message: m, data: Optional<CalendarSlice>.none)
        }
        switch remOutcome {
        case .ok(let (list, slice)):
            reminders = list
            await hub.publish("reminders", status: .ok, message: nil, data: slice)
        case .unavailable(let m): reminders = []; await hub.publish("reminders", status: .unavailable, message: m, data: Optional<RemindersSlice>.none)
        case .denied(let m): reminders = []; await hub.publish("reminders", status: .denied, message: m, data: Optional<RemindersSlice>.none)
        case .error(let m): await hub.publish("reminders", status: .error, message: m, data: Optional<RemindersSlice>.none)
        }
    }

    private func load<T>(_ auth: CalAuth, _ label: String, _ read: () async throws -> T) async -> Outcome<T> {
        switch auth {
        case .notDetermined: return .unavailable("Grant access")
        case .denied: return .denied("\(label) access denied — enable Ledge in System Settings › Privacy & Security › \(label)")
        case .granted:
            do { return .ok(try await read()) } catch { return .error("\(label) could not be read") }
        }
    }
}

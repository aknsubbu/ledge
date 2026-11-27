import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeMac

/// In-memory EventKit double. Never touches the real calendar or reminder store.
final class CalendarStoreFake: EventStoreAdapter, @unchecked Sendable {
    private let lock = NSLock()
    private var _auth: CalAuthState
    private var _events: [CalEvent] = []
    private var _reminders: [CalReminder] = []
    private var _eventRanges: [(from: Date, to: Date)] = []
    private var _reminderCutoffs: [Date] = []
    private var _authReads = 0
    private var _completions: [(id: String, done: Bool)] = []
    private var _completionError: Error?
    private let continuation: AsyncStream<Void>.Continuation
    let changes: AsyncStream<Void>

    init(auth: CalAuthState = CalAuthState(events: .granted, reminders: .granted)) {
        _auth = auth
        (changes, continuation) = AsyncStream<Void>.makeStream()
    }

    var auth: CalAuthState {
        get { lock.withLock { _auth } }
        set { lock.withLock { _auth = newValue } }
    }
    var events: [CalEvent] {
        get { lock.withLock { _events } }
        set { lock.withLock { _events = newValue } }
    }
    var reminders: [CalReminder] {
        get { lock.withLock { _reminders } }
        set { lock.withLock { _reminders = newValue } }
    }
    var completionError: Error? {
        get { lock.withLock { _completionError } }
        set { lock.withLock { _completionError = newValue } }
    }
    var eventRanges: [(from: Date, to: Date)] { lock.withLock { _eventRanges } }
    var reminderCutoffs: [Date] { lock.withLock { _reminderCutoffs } }
    var authReads: Int { lock.withLock { _authReads } }
    var completions: [(id: String, done: Bool)] { lock.withLock { _completions } }

    func emitChange() { continuation.yield() }

    func authorization() -> CalAuthState {
        lock.withLock { _authReads += 1; return _auth }
    }

    func requestAccess() async -> CalAuthState { auth }

    func events(from: Date, to: Date) async throws -> [CalEvent] {
        lock.withLock { _eventRanges.append((from, to)); return _events }
    }

    func reminders(dueBefore: Date) async throws -> [CalReminder] {
        lock.withLock { _reminderCutoffs.append(dueBefore); return _reminders }
    }

    /// Updates its own state like EventKit would, so a later change-triggered refresh cannot revert the toggle.
    func setReminderCompleted(id: String, done: Bool) async throws {
        try lock.withLock {
            if let e = _completionError { throw e }
            _completions.append((id, done))
            if let i = _reminders.firstIndex(where: { $0.id == id }) {
                _reminders[i].completed = done
                _reminders[i].completedAt = done ? Date() : nil
            }
        }
    }
}

final class CalendarOpenerFake: URLOpening, @unchecked Sendable {
    private let lock = NSLock()
    private var _opened: [URL] = []
    var result = true
    var opened: [URL] { lock.withLock { _opened } }
    func open(_ url: URL) async -> Bool {
        lock.withLock { _opened.append(url) }
        return result
    }
}

/// Everything a service test needs, with its own hub, clock and temp directory (tests run in parallel).
struct CalendarHarness {
    let service: CalendarService
    let store: CalendarStoreFake
    let opener: CalendarOpenerFake
    let clock: ManualClock
    let hub: Hub
    let activate: AsyncStream<Void>.Continuation
    let calendar: Calendar

    init(now: Date, calendar: Calendar = calendarTestCalendar(), auth: CalAuthState = CalAuthState(events: .granted, reminders: .granted)) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-cal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        hub = Hub(paths: Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot")))
        store = CalendarStoreFake(auth: auth)
        opener = CalendarOpenerFake()
        clock = ManualClock(start: now)
        self.calendar = calendar
        let (stream, cont) = AsyncStream<Void>.makeStream()
        activate = cont
        service = CalendarService(store: store, opener: opener, clock: clock, calendar: calendar, activations: stream)
    }

    func start() async { await hub.setServices([service]); await service.start(hub: hub) }

    /// Polls the hub until `predicate` holds for the slice envelope, bounded at 3 s.
    func waitForSlice(_ name: String, timeout: TimeInterval = 3, _ predicate: @Sendable (AnySliceEnvelope) -> Bool = { _ in true }) async -> AnySliceEnvelope? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let env = await hub.snapshot()[name], predicate(env) { return env }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await hub.snapshot()[name]
    }

    func calendarSlice(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status != .loading }) async -> AnySliceEnvelope? {
        await waitForSlice("calendar", predicate)
    }
    func remindersSlice(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status != .loading }) async -> AnySliceEnvelope? {
        await waitForSlice("reminders", predicate)
    }

    func waitForSleepers(_ n: Int = 1) async {
        let deadline = Date().addingTimeInterval(3)
        while clock.sleeperCount < n && Date() < deadline { try? await Task.sleep(for: .milliseconds(5)) }
    }

    func call(_ action: String, _ json: String) async throws -> Data? {
        try await service.handle(action: action, params: Data(json.utf8))
    }
}

func calendarTestCalendar(_ zone: String = "America/New_York") -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: zone)!
    return c
}

func calendarTestDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, calendar: Calendar = calendarTestCalendar()) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

func calendarTestEvent(_ id: String = "e1", _ title: String = "Event", start: Date, minutes: Int = 30, allDay: Bool = false,
                       url: URL? = nil, location: String? = nil, notes: String? = nil, declined: Bool = false) -> CalEvent {
    CalEvent(id: id, title: title, start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)), allDay: allDay,
             url: url, location: location, notes: notes, declined: declined)
}

func calendarTestReminder(_ id: String, _ title: String = "Task", due: Date? = nil, completed: Bool = false, completedAt: Date? = nil) -> CalReminder {
    CalReminder(id: id, title: title, due: due, completed: completed, completedAt: completedAt)
}

extension AnySliceEnvelope {
    func decoded<T: Decodable>(_ type: T.Type) -> T? {
        guard let data else { return nil }
        guard let bytes = try? JSONEncoder().encode(data) else { return nil }
        return try? JSONDecoder().decode(T.self, from: bytes)
    }
}

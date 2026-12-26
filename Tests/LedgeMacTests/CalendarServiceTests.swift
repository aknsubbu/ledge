import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct CalendarServiceTests {
    private let hour: TimeInterval = 3600

    // MARK: day range

    @Test func testTodayRangeSpansDSTDays() async throws {
        let cal = calendarTestCalendar()
        for (day, hours) in [((2026, 3, 8), 23.0), ((2026, 11, 1), 25.0)] {
            // The fetch runs to the end of tomorrow; today itself is the odd-length day.
            let now = calendarTestDate(day.0, day.1, day.2, 0, 30, calendar: cal)
            let h = try CalendarHarness(now: now, calendar: cal)
            await h.start()
            _ = await h.calendarSlice()
            _ = await h.remindersSlice()
            let range = try #require(h.store.eventRanges.first)
            let startOfDay = cal.startOfDay(for: now)
            let nextMidnight = cal.date(byAdding: .day, value: 1, to: startOfDay)!
            #expect(range.from == startOfDay)
            #expect(range.to == cal.date(byAdding: .day, value: 2, to: startOfDay)!)
            #expect(range.to.timeIntervalSince(range.from) == (hours + 24) * hour)
            #expect(h.store.reminderCutoffs.first == nextMidnight)
            await h.service.stop()
        }
    }

    @Test func testEventFetchWindowRunsToTheEndOfTomorrow() async throws {
        let now = calendarTestDate(2026, 11, 26, 20, 0)
        let h = try CalendarHarness(now: now)
        await h.start()
        _ = await h.calendarSlice()
        let range = try #require(h.store.eventRanges.first)
        #expect(range.to == calendarTestDate(2026, 11, 28))
        await h.service.stop()
    }

    // MARK: today / next

    @Test func testTomorrowHoldsOnlyTomorrowsEventsAllDayFirst() async throws {
        let now = calendarTestDate(2026, 11, 26, 20, 0)
        let h = try CalendarHarness(now: now)
        var declined = calendarTestEvent("d", "Declined", start: calendarTestDate(2026, 11, 27, 8, 0))
        declined.declined = true
        h.store.events = [
            calendarTestEvent("n", "Tonight", start: now.addingTimeInterval(hour)),
            calendarTestEvent("l", "Late", start: calendarTestDate(2026, 11, 27, 15, 0)),
            calendarTestEvent("e", "Early", start: calendarTestDate(2026, 11, 27, 9, 0)),
            calendarTestEvent("a", "Holiday", start: calendarTestDate(2026, 11, 27), minutes: 24 * 60, allDay: true),
            calendarTestEvent("o", "Day after", start: calendarTestDate(2026, 11, 28, 9, 0)),
            declined,
        ]
        await h.start()
        let cal = try #require(await h.calendarSlice()).decoded(CalendarSlice.self)
        #expect(cal?.today.map(\.title) == ["Tonight"])
        #expect(cal?.tomorrow?.map(\.title) == ["Holiday", "Early", "Late"])
        await h.service.stop()
    }

    @Test func testAllDayEventNeverBecomesNext() async throws {
        let now = calendarTestDate(2026, 11, 26, 9, 0)
        let h = try CalendarHarness(now: now)
        let allDay = calendarTestEvent("a", "Holiday", start: calendarTestDate(2026, 11, 26), minutes: 24 * 60, allDay: true)
        let timed = calendarTestEvent("t", "Standup", start: now.addingTimeInterval(3 * hour))
        h.store.events = [allDay, timed]
        await h.start()
        var cal = try #require(await h.calendarSlice()).decoded(CalendarSlice.self)
        #expect(cal?.next?.title == "Standup")
        #expect(cal?.today.map(\.title) == ["Holiday", "Standup"])   // all-day first
        h.store.events = [allDay]
        h.store.emitChange()
        let env = await h.calendarSlice { $0.decoded(CalendarSlice.self)?.next == nil && $0.status == .ok }
        cal = env?.decoded(CalendarSlice.self)
        #expect(cal?.next == nil)
        #expect(cal?.today.count == 1)
        await h.service.stop()
    }

    @Test func testDeclinedEventExcludedFromTodayAndNext() async throws {
        let now = calendarTestDate(2026, 11, 26, 9, 0)
        let h = try CalendarHarness(now: now)
        h.store.events = [
            calendarTestEvent("d", "Declined", start: now.addingTimeInterval(hour), declined: true),
            calendarTestEvent("k", "Kept", start: now.addingTimeInterval(2 * hour)),
        ]
        await h.start()
        let cal = try #require(await h.calendarSlice()).decoded(CalendarSlice.self)
        #expect(cal?.next?.title == "Kept")
        #expect(cal?.today.map(\.title) == ["Kept"])
        await h.service.stop()
    }

    @Test func testInProgressEventIsNext() async throws {
        let now = calendarTestDate(2026, 11, 26, 10, 15)
        let h = try CalendarHarness(now: now)
        h.store.events = [calendarTestEvent("p", "Running", start: now.addingTimeInterval(-15 * 60), minutes: 30)]
        await h.start()
        let cal = try #require(await h.calendarSlice()).decoded(CalendarSlice.self)
        #expect(cal?.next?.title == "Running")
        await h.service.stop()
    }

    @Test func testEndedEventIsNotNext() async throws {
        let now = calendarTestDate(2026, 11, 26, 10, 15)
        let h = try CalendarHarness(now: now)
        // Ends exactly at `now`: end > now is false.
        h.store.events = [calendarTestEvent("o", "Over", start: now.addingTimeInterval(-30 * 60), minutes: 30)]
        await h.start()
        let cal = try #require(await h.calendarSlice()).decoded(CalendarSlice.self)
        #expect(cal?.next == nil)
        #expect(cal?.today.map(\.title) == ["Over"])
        await h.service.stop()
    }

    @Test func testEventBeyond12hIsNotNext() async throws {
        let now = calendarTestDate(2026, 11, 26, 8, 0)
        let late = try CalendarHarness(now: now)
        late.store.events = [calendarTestEvent("l", "Late", start: now.addingTimeInterval(12 * hour + 1))]
        await late.start()
        #expect(try #require(await late.calendarSlice()).decoded(CalendarSlice.self)?.next == nil)
        await late.service.stop()

        let edge = try CalendarHarness(now: now)
        edge.store.events = [calendarTestEvent("e", "Edge", start: now.addingTimeInterval(12 * hour))]
        await edge.start()
        #expect(try #require(await edge.calendarSlice()).decoded(CalendarSlice.self)?.next?.title == "Edge")
        await edge.service.stop()
    }

    @Test func testNextLooksPastMidnight() async throws {
        let now = calendarTestDate(2026, 11, 26, 20, 0)
        let h = try CalendarHarness(now: now)
        h.store.events = [calendarTestEvent("m", "Early", start: calendarTestDate(2026, 11, 27, 6, 0))]
        await h.start()
        let cal = try #require(await h.calendarSlice()).decoded(CalendarSlice.self)
        #expect(cal?.next?.title == "Early")
        #expect(cal?.today.isEmpty == true)   // tomorrow's event is not in today's list
        await h.service.stop()
    }

    @Test func testRecurringInstancesGetDistinctIds() async throws {
        let now = calendarTestDate(2026, 11, 26, 8, 0)
        let h = try CalendarHarness(now: now)
        // EventKit gives every instance of a recurring series the same eventIdentifier.
        h.store.events = [
            calendarTestEvent("series", "Daily", start: now.addingTimeInterval(hour)),
            calendarTestEvent("series", "Daily", start: now.addingTimeInterval(5 * hour)),
        ]
        await h.start()
        let cal = try #require(await h.calendarSlice()).decoded(CalendarSlice.self)
        let ids = cal?.today.map(\.id) ?? []
        #expect(Set(ids).count == 2)
        #expect(ids.first == CalendarEventID.make(identifier: "series", start: now.addingTimeInterval(hour)))
        #expect(CalendarEventID.make(identifier: "x", start: Date(timeIntervalSince1970: 1_700_000_000)) == "x#1700000000")
        await h.service.stop()
    }

    @Test func testSliceTimesAreUnixSecondsAndJoinUrlIsSet() async throws {
        let now = calendarTestDate(2026, 11, 26, 8, 0)
        let h = try CalendarHarness(now: now)
        let start = now.addingTimeInterval(hour)
        h.store.events = [calendarTestEvent("j", "Sync", start: start, minutes: 45, notes: "https://zoom.us/j/123")]
        await h.start()
        let ev = try #require(await h.calendarSlice()).decoded(CalendarSlice.self)?.next
        #expect(ev?.start == Int(start.timeIntervalSince1970))
        #expect(ev?.end == Int(start.timeIntervalSince1970) + 45 * 60)
        #expect(ev?.joinUrl == "https://zoom.us/j/123")
        await h.service.stop()
    }

    // MARK: reminders

    @Test func testRemindersFilterOverdueTodayAndCompletedToday() async throws {
        let now = calendarTestDate(2026, 11, 26, 12, 0)
        let h = try CalendarHarness(now: now)
        h.store.reminders = [
            calendarTestReminder("overdue", due: calendarTestDate(2026, 11, 24, 9)),
            calendarTestReminder("today", due: calendarTestDate(2026, 11, 26, 17)),
            calendarTestReminder("tomorrow", due: calendarTestDate(2026, 11, 27, 9)),
            calendarTestReminder("doneYesterday", due: calendarTestDate(2026, 11, 25, 9), completed: true,
                                 completedAt: calendarTestDate(2026, 11, 25, 10)),
            calendarTestReminder("doneToday", due: calendarTestDate(2026, 11, 25, 9), completed: true,
                                 completedAt: calendarTestDate(2026, 11, 26, 8)),
        ]
        await h.start()
        let rem = try #require(await h.remindersSlice()).decoded(RemindersSlice.self)
        #expect(Set(rem?.today.map(\.id) ?? []) == ["overdue", "today", "doneToday"])
        #expect(rem?.openCount == 2)
        #expect(rem?.today.first { $0.id == "doneToday" }?.done == true)
        #expect(rem?.today.first { $0.id == "today" }?.due == Int(calendarTestDate(2026, 11, 26, 17).timeIntervalSince1970))
        await h.service.stop()
    }

    @Test func testReminderToggleRoundTrip() async throws {
        let now = calendarTestDate(2026, 11, 26, 12, 0)
        let h = try CalendarHarness(now: now)
        h.store.reminders = [
            calendarTestReminder("r1", due: calendarTestDate(2026, 11, 26, 15)),
            calendarTestReminder("r2", due: calendarTestDate(2026, 11, 26, 16)),
        ]
        await h.start()
        #expect(try #require(await h.remindersSlice()).decoded(RemindersSlice.self)?.openCount == 2)

        _ = try await h.call("reminders.toggle", #"{"id":"r1","done":true}"#)
        #expect(h.store.completions.map(\.id) == ["r1"] && h.store.completions.map(\.done) == [true])
        var rem = try #require(await h.remindersSlice()).decoded(RemindersSlice.self)
        #expect(rem?.openCount == 1)
        #expect(rem?.today.first { $0.id == "r1" }?.done == true)

        _ = try await h.call("reminders.toggle", #"{"id":"r1","done":false}"#)
        #expect(h.store.completions.last?.done == false)
        rem = try #require(await h.remindersSlice()).decoded(RemindersSlice.self)
        #expect(rem?.openCount == 2)
        #expect(rem?.today.first { $0.id == "r1" }?.done == false)
        await h.service.stop()
    }

    @Test func testToggleUnknownIdIsNotFound() async throws {
        let h = try CalendarHarness(now: calendarTestDate(2026, 11, 26, 12, 0))
        await h.start()
        _ = await h.remindersSlice()
        await #expect(throws: LedgeError(code: .notFound, message: "Reminder not found")) {
            _ = try await h.call("reminders.toggle", #"{"id":"nope","done":true}"#)
        }
        #expect(h.store.completions.isEmpty)
        await h.service.stop()
    }

    @Test func testToggleStoreFailureIsInternalAndSliceUnchanged() async throws {
        struct Boom: Error {}
        let h = try CalendarHarness(now: calendarTestDate(2026, 11, 26, 12, 0))
        h.store.reminders = [calendarTestReminder("r1", due: calendarTestDate(2026, 11, 26, 15))]
        h.store.completionError = Boom()
        await h.start()
        _ = await h.remindersSlice()
        await #expect(throws: LedgeError.self) { _ = try await h.call("reminders.toggle", #"{"id":"r1","done":true}"#) }
        let rem = try #require(await h.remindersSlice()).decoded(RemindersSlice.self)
        #expect(rem?.openCount == 1)
        await h.service.stop()
    }

    @Test func testBadParamsAreBadRequestAndOtherActionsAreNotMine() async throws {
        let h = try CalendarHarness(now: calendarTestDate(2026, 11, 26, 12, 0))
        await #expect(throws: LedgeError.self) { _ = try await h.call("reminders.toggle", #"{"id":1}"#) }
        await #expect(throws: LedgeError.self) { _ = try await h.call("calendar.join", "{}") }
        #expect(try await h.call("media.command", "{}") == nil)
    }

    // MARK: join

    @Test func testCalendarJoinOpensExtractedUrl() async throws {
        let now = calendarTestDate(2026, 11, 26, 8, 0)
        let h = try CalendarHarness(now: now)
        let start = now.addingTimeInterval(hour)
        h.store.events = [calendarTestEvent("z", "Sync", start: start, notes: "Join: https://zoom.us/j/123456789?pwd=abc.")]
        await h.start()
        let id = try #require(await h.calendarSlice()).decoded(CalendarSlice.self)?.next?.id
        let result = try await h.call("calendar.join", #"{"eventId":"\#(id ?? "")"}"#)
        #expect(result != nil)
        #expect(h.opener.opened == [URL(string: "https://zoom.us/j/123456789?pwd=abc")!])
        await h.service.stop()
    }

    @Test func testJoinWithoutLinkIsInvalidState() async throws {
        let now = calendarTestDate(2026, 11, 26, 8, 0)
        let h = try CalendarHarness(now: now)
        h.store.events = [calendarTestEvent("n", "Lunch", start: now.addingTimeInterval(hour), location: "Cafe")]
        await h.start()
        let id = try #require(await h.calendarSlice()).decoded(CalendarSlice.self)?.next?.id ?? ""
        do {
            _ = try await h.call("calendar.join", #"{"eventId":"\#(id)"}"#)
            Issue.record("expected invalidState")
        } catch let e as LedgeError {
            #expect(e.code == .invalidState)
        }
        #expect(h.opener.opened.isEmpty)
        await h.service.stop()
    }

    @Test func testJoinUnknownEventIsNotFound() async throws {
        let h = try CalendarHarness(now: calendarTestDate(2026, 11, 26, 8, 0))
        await h.start()
        _ = await h.calendarSlice()
        do {
            _ = try await h.call("calendar.join", #"{"eventId":"ghost#1"}"#)
            Issue.record("expected notFound")
        } catch let e as LedgeError {
            #expect(e.code == .notFound)
        }
        await h.service.stop()
    }

    @Test func testJoinOpenFailureIsInternal() async throws {
        let now = calendarTestDate(2026, 11, 26, 8, 0)
        let h = try CalendarHarness(now: now)
        h.store.events = [calendarTestEvent("z", "Sync", start: now.addingTimeInterval(hour), url: URL(string: "https://zoom.us/j/1"))]
        h.opener.result = false
        await h.start()
        let id = try #require(await h.calendarSlice()).decoded(CalendarSlice.self)?.next?.id ?? ""
        do {
            _ = try await h.call("calendar.join", #"{"eventId":"\#(id)"}"#)
            Issue.record("expected internal")
        } catch let e as LedgeError {
            #expect(e.code == .internal)
        }
        await h.service.stop()
    }

    // MARK: permissions (Review Focus 5)

    @Test func testNotDeterminedPublishesUnavailableGrantAccess() async throws {
        let h = try CalendarHarness(now: calendarTestDate(2026, 11, 26, 8, 0),
                                    auth: CalAuthState(events: .notDetermined, reminders: .notDetermined))
        await h.start()
        let cal = try #require(await h.calendarSlice())
        let rem = try #require(await h.remindersSlice())
        #expect(cal.status == .unavailable && cal.message == "Grant access" && cal.data == nil)
        #expect(rem.status == .unavailable && rem.message == "Grant access" && rem.data == nil)
        #expect(h.store.eventRanges.isEmpty && h.store.reminderCutoffs.isEmpty)   // no data access without a grant
        await h.service.stop()
    }

    @Test func testDeniedPublishesDeniedNamingCalendars() async throws {
        let h = try CalendarHarness(now: calendarTestDate(2026, 11, 26, 8, 0),
                                    auth: CalAuthState(events: .denied, reminders: .denied))
        await h.start()
        let cal = try #require(await h.calendarSlice())
        let rem = try #require(await h.remindersSlice())
        #expect(cal.status == .denied)
        #expect(cal.message == "Calendars access denied — enable Ledge in System Settings › Privacy & Security › Calendars")
        #expect(rem.status == .denied)
        #expect(rem.message == "Reminders access denied — enable Ledge in System Settings › Privacy & Security › Reminders")
        #expect(cal.data == nil && rem.data == nil)
        await h.service.stop()
    }

    @Test func testRemindersDeniedWhileCalendarsGranted() async throws {
        let h = try CalendarHarness(now: calendarTestDate(2026, 11, 26, 8, 0),
                                    auth: CalAuthState(events: .granted, reminders: .denied))
        await h.start()
        let cal = try #require(await h.calendarSlice())
        let rem = try #require(await h.remindersSlice())
        #expect(cal.status == .ok)
        #expect(rem.status == .denied)
        #expect(rem.message?.contains("Reminders") == true)
        await h.service.stop()
    }

    // MARK: refresh triggers

    @Test func testStoreChangeTriggersRefresh() async throws {
        let now = calendarTestDate(2026, 11, 26, 8, 0)
        let h = try CalendarHarness(now: now)
        await h.start()
        #expect(try #require(await h.calendarSlice()).decoded(CalendarSlice.self)?.today.isEmpty == true)
        h.store.events = [calendarTestEvent("n", "New", start: now.addingTimeInterval(hour))]
        h.store.emitChange()
        let env = await h.calendarSlice { $0.decoded(CalendarSlice.self)?.today.count == 1 }
        #expect(env?.decoded(CalendarSlice.self)?.today.first?.title == "New")
        await h.service.stop()
    }

    @Test func testActivationTriggersRefresh() async throws {
        let h = try CalendarHarness(now: calendarTestDate(2026, 11, 26, 8, 0), auth: CalAuthState(events: .notDetermined, reminders: .notDetermined))
        await h.start()
        _ = await h.calendarSlice()
        h.store.auth = CalAuthState(events: .granted, reminders: .granted)
        h.activate.yield()
        let env = await h.calendarSlice { $0.status == .ok }
        #expect(env?.status == .ok)
        await h.service.stop()
    }

    @Test func testSixtySecondTickRefreshesAndPicksUpGrant() async throws {
        let h = try CalendarHarness(now: calendarTestDate(2026, 11, 26, 8, 0), auth: CalAuthState(events: .notDetermined, reminders: .notDetermined))
        await h.start()
        #expect(try #require(await h.calendarSlice()).status == .unavailable)
        await h.waitForSleepers()
        h.store.auth = CalAuthState(events: .granted, reminders: .granted)
        h.clock.advance(by: .seconds(60))
        let cal = await h.calendarSlice { $0.status == .ok }
        let rem = await h.remindersSlice { $0.status == .ok }
        #expect(cal?.status == .ok && rem?.status == .ok)
        await h.service.stop()
    }

    @Test func testStopCancelsRefreshLoop() async throws {
        let h = try CalendarHarness(now: calendarTestDate(2026, 11, 26, 8, 0))
        await h.start()
        _ = await h.calendarSlice()
        await h.waitForSleepers()
        await h.service.stop()
        let deadline = Date().addingTimeInterval(3)
        while h.clock.sleeperCount > 0 && Date() < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(h.clock.sleeperCount == 0)
        let reads = h.store.authReads
        h.clock.advance(by: .seconds(120))
        h.store.emitChange()
        h.activate.yield()
        try await Task.sleep(for: .milliseconds(100))
        #expect(h.store.authReads == reads)
    }

    @Test func testPermissionsRequestForCalendarsKicksRefreshAndIsNotConsumed() async throws {
        let h = try CalendarHarness(now: calendarTestDate(2026, 11, 26, 8, 0), auth: CalAuthState(events: .notDetermined, reminders: .notDetermined))
        await h.start()
        _ = await h.calendarSlice()
        let reads = h.store.authReads
        h.store.auth = CalAuthState(events: .granted, reminders: .granted)
        // Returns nil so a later service (I1) still receives the request.
        let result = try await h.call("permissions.request", #"{"kind":"calendars"}"#)
        #expect(result == nil)
        let env = await h.calendarSlice { $0.status == .ok }
        #expect(env?.status == .ok)
        #expect(h.store.authReads > reads)
        // Other kinds are ignored.
        let other = h.store.authReads
        #expect(try await h.call("permissions.request", #"{"kind":"microphone"}"#) == nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(h.store.authReads == other)
        await h.service.stop()
    }

    @Test func testStartPublishesLoadingBeforeAnyStoreAccess() async throws {
        let h = try CalendarHarness(now: calendarTestDate(2026, 11, 26, 8, 0))
        let updates = await h.hub.subscribe()
        await h.start()
        var first: [String: SliceStatus] = [:]
        for await u in updates {
            if first[u.name] == nil { first[u.name] = u.envelope.status }
            if first.count == 2 { break }
        }
        #expect(first["calendar"] == .loading && first["reminders"] == .loading)
        await h.service.stop()
    }
}

import Foundation
import Testing
import LedgeProto
@testable import LedgeCore

/// Repo root from this file: Tests/LedgeCoreTests/Stores/<file>.swift.
private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

private struct Harness {
    let service: SettingsService
    let hub: Hub
    let clock: ManualClock
    let paths: Paths
    var settingsURL: URL { paths.appSupport.appendingPathComponent("settings.json") }
    var notesURL: URL { paths.appSupport.appendingPathComponent("notes.md") }
}

private func startService(
    paths: Paths? = nil, clock: ManualClock = ManualClock(), migrations: SettingsMigration = SettingsMigration()
) async throws -> Harness {
    let p = try paths ?? makeTestPaths()
    let hub = Hub(paths: p, clock: clock)
    let service = SettingsService(clock: clock, migrations: migrations)
    await service.start(hub: hub)
    return Harness(service: service, hub: hub, clock: clock, paths: p)
}

private func jsonObject<T: Encodable>(_ value: T) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! [String: Any]
}

private func bytes(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject: object) }

private func call(_ h: Harness, _ action: String, _ object: Any = [String: Any]()) async throws -> Data? {
    try await h.service.handle(action: action, params: bytes(object))
}

/// The thrown `LedgeError`, or nil when the call succeeded.
private func failure(_ body: () async throws -> Void) async -> LedgeError? {
    do { try await body(); return nil } catch let e as LedgeError { return e } catch { return nil }
}

private func decodeSlice<T: Decodable>(_ snap: [String: AnySliceEnvelope], _ name: String, as: T.Type) throws -> T {
    let data = try #require(snap[name]?.data)
    return try JSONDecoder().decode(T.self, from: JSONEncoder().encode(data))
}

private func decodeValue<T: Decodable>(_ value: JSONValue, as: T.Type) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
}

/// Lets spawned tasks run until `condition` holds (bounded; no wall-clock sleeps).
private func settle(_ condition: () async -> Bool) async {
    for _ in 0..<2000 {
        if await condition() { return }
        await Task.yield()
    }
}

private func snapshotState(_ h: Harness) async -> TimerState? {
    try? decodeSlice(await h.hub.snapshot(), "timer", as: TimerSlice.self).state
}

@Suite struct SettingsServiceTests {
    @Test func countdownPersistsAndCanBeCleared() async throws {
        let h = try await startService()
        var settings = await h.hub.settings()
        settings.countdown = SettingsCountdown(label: "Trip", date: "2032-02-29")
        _ = try await call(h, "settings.set", jsonObject(settings))
        await h.service.stop()
        let reloaded = try await startService(paths: h.paths)
        #expect(await reloaded.hub.settings() == settings)
        settings.countdown = nil
        _ = try await call(reloaded, "settings.set", jsonObject(settings))
        #expect(try decodeSlice(await reloaded.hub.snapshot(), "settings", as: SettingsSlice.self) == settings)
        await reloaded.service.stop()
        let cleared = try await startService(paths: h.paths)
        #expect(await cleared.hub.settings() == settings)
        await cleared.service.stop()
    }

    @Test func testDefaultsOnFreshHome() async throws {
        let h = try await startService()
        let snap = await h.hub.snapshot()
        for name in ["settings", "layout", "modes", "note", "timer"] {
            #expect(snap[name]?.status == .ok, "\(name) should be ok on a fresh home")
        }
        let settings = try decodeSlice(snap, "settings", as: SettingsSlice.self)
        #expect(settings.approvalTimeoutSec == 50)
        #expect(settings.onApprovalTimeout == .fallthrough)
        #expect(settings.units == .f)
        #expect(settings.scanRoots == ["~/Dev"])
        #expect(settings.pinnedServers.isEmpty)
        #expect(settings.dock.count == 8)
        #expect(settings.promptTemplates.map(\.id) == ["run-tests", "summarize", "review-diff", "commit"])
        #expect(settings.ui.mode == .window)
        #expect(await h.hub.settings() == settings)

        let layout = try decodeSlice(snap, "layout", as: LayoutSlice.self)
        #expect(layout.placed["clock"] == [0, 0, 3, 2])
        #expect(layout.placed.count == 7)

        let modes = try decodeSlice(snap, "modes", as: ModesSlice.self)
        #expect(modes.active == nil)
        #expect(modes.presets.map(\.id) == ["deep-work", "study", "meeting", "break"])

        let timer = try decodeSlice(snap, "timer", as: TimerSlice.self)
        #expect(timer.state == .idle)
        #expect(timer.durationSec == 1500)

        #expect(try decodeSlice(snap, "note", as: NoteSlice.self).text == "")
        #expect(!FileManager.default.fileExists(atPath: h.settingsURL.path), "a fresh start writes nothing")
    }

    @Test func testSettingsRoundTripSurvivesRestart() async throws {
        let h = try await startService()
        var s = SettingsDefaults.settings
        s.approvalTimeoutSec = 30
        s.units = .c
        s.pinnedServers = [PinnedServer(key: "web", label: "Web", port: 3000)]
        s.ui.mode = .both
        s.lan.port = 50000
        s.lan.blockedActions = ["proc.terminate"]
        #expect(await failure { _ = try await call(h, "settings.set", try jsonObject(s)) } == nil)

        let again = try await startService(paths: h.paths)
        #expect(try decodeSlice(await again.hub.snapshot(), "settings", as: SettingsSlice.self) == s)
        #expect(await again.hub.settings() == s)
    }

    @Test func testInvalidSettingsRejected() async throws {
        typealias Edit = (inout [String: Any]) -> Void
        let cases: [(String, Edit)] = [
            ("approvalTimeoutSec 4", { $0["approvalTimeoutSec"] = 4 }),
            ("approvalTimeoutSec 301", { $0["approvalTimeoutSec"] = 301 }),
            ("onApprovalTimeout maybe", { $0["onApprovalTimeout"] = "maybe" }),
            ("units K", { $0["units"] = "K" }),
            ("pinned port 0", { $0["pinnedServers"] = [["key": "a", "label": "A", "port": 0]] }),
            ("pinned port 70000", { $0["pinnedServers"] = [["key": "a", "label": "A", "port": 70000]] }),
            ("pinned duplicate key", { $0["pinnedServers"] = [["key": "a", "label": "A", "port": 1], ["key": "a", "label": "B", "port": 2]] }),
            ("pinned empty label", { $0["pinnedServers"] = [["key": "a", "label": "", "port": 1]] }),
            ("ui.mode tablet", { $0["ui"] = ["mode": "tablet"] }),
            ("lan.port 80", { $0["lan"] = ["port": 80, "hostnames": [], "blockedActions": []] }),
            ("lan.blockedActions unknown", { $0["lan"] = ["port": 47822, "hostnames": [], "blockedActions": ["not.an.action"]] }),
            ("dock 9 entries", { $0["dock"] = Array(repeating: "com.example.app", count: 9) }),
            ("template with newline", { $0["promptTemplates"] = [["id": "a", "label": "A", "text": "one\ntwo"]] }),
            ("version 2", { $0["version"] = 2 }),
            ("city lat 100", { $0["city"] = ["label": "X", "lat": 100, "lon": 0] }),
            ("countdown bad date", { $0["countdown"] = ["label": "x", "date": "tomorrow"] }),
        ]
        for (label, edit) in cases {
            let h = try await startService()
            var object = try jsonObject(SettingsDefaults.settings)
            edit(&object)
            let error = await failure { _ = try await call(h, "settings.set", object) }
            #expect(error?.code == .badRequest, "\(label) must be rejected with badRequest")
            #expect(!FileManager.default.fileExists(atPath: h.settingsURL.path), "\(label) must not write the file")
            #expect(await h.hub.settings() == SettingsDefaults.settings, "\(label) must not change the slice")
        }
    }

    @Test(arguments: ["no-lan", "no-scanRoots", "no-repoOpener"])
    func testSettingsSetRequiresScanRootsRepoOpenerAndLan(_ tag: String) async throws {
        let url = repoRoot.appendingPathComponent("contracts/negative/actions/settings.set.request.\(tag).json")
        let body = try Data(contentsOf: url)
        let h = try await startService()
        let error = await failure { _ = try await h.service.handle(action: "settings.set", params: body) }
        #expect(error?.code == .badRequest)
        #expect(!FileManager.default.fileExists(atPath: h.settingsURL.path))
    }

    @Test func testLanBlockedActionsAreExactlyTheContractActions() throws {
        let schema = try JSONSerialization.jsonObject(
            with: Data(contentsOf: repoRoot.appendingPathComponent("contracts/schema/actions.json"))
        ) as! [String: Any]
        let names = Set((schema["properties"] as! [String: Any]).keys)
        #expect(SettingsValidation.knownActions == names)
        #expect(names.count == 52)
    }

    @Test func testLayoutValidation() async throws {
        let h = try await startService()
        let bad: [(String, [String: Any])] = [
            ("x+w > 6", ["clock": [5, 0, 2, 1]]),
            ("y+h > 4", ["clock": [0, 3, 1, 2]]),
            ("w 0", ["clock": [0, 0, 0, 1]]),
            ("h 0", ["clock": [0, 0, 1, 0]]),
            ("negative x", ["clock": [-1, 0, 1, 1]]),
            ("overlap", ["clock": [0, 0, 3, 2], "next": [2, 0, 2, 1]]),
            ("empty key", ["": [0, 0, 1, 1]]),
        ]
        for (label, placed) in bad {
            let error = await failure { _ = try await call(h, "layout.set", ["version": 1, "placed": placed]) }
            #expect(error?.code == .badRequest, "\(label) must be rejected")
        }
        let wrongVersion = await failure { _ = try await call(h, "layout.set", ["version": 2, "placed": [String: Any]()]) }
        #expect(wrongVersion?.code == .badRequest)
        #expect(try decodeSlice(await h.hub.snapshot(), "layout", as: LayoutSlice.self) == SettingsDefaults.layout)

        let result = try await call(h, "layout.set", try jsonObject(SettingsDefaults.layout))
        #expect(result == Data("{}".utf8))
        #expect(try decodeSlice(await h.hub.snapshot(), "layout", as: LayoutSlice.self) == SettingsDefaults.layout)
    }

    @Test func testCorruptFileFallsBackToDefaultAndBacksUp() async throws {
        let paths = try makeTestPaths()
        let h0 = try await startService(paths: paths)
        try Data("not json {".utf8).write(to: h0.settingsURL)
        let h = try await startService(paths: paths)
        let snap = await h.hub.snapshot()
        #expect(snap["settings"]?.status == .ok)
        #expect(try decodeSlice(snap, "settings", as: SettingsSlice.self) == SettingsDefaults.settings)
        let names = try FileManager.default.contentsOfDirectory(atPath: paths.appSupport.path)
        #expect(names.contains { $0.hasPrefix("settings.json.corrupt-") })
    }

    @Test func testMigrationHookRunsAndRewrites() async throws {
        let paths = try makeTestPaths()
        let v1 = try jsonObject(SettingsDefaults.settings)
        try bytes(v1).write(to: paths.appSupport.appendingPathComponent("settings.json"))

        let step: SettingsMigration.Step = { value in
            var object = value.objectValue ?? [:]
            object["version"] = .int(2)
            object["approvalTimeoutSec"] = .int(60)
            return .object(object)
        }
        let h = try await startService(paths: paths, migrations: SettingsMigration(steps: [1: step], currentVersion: 2))
        let slice = try decodeSlice(await h.hub.snapshot(), "settings", as: SettingsSlice.self)
        #expect(slice.version == 2)
        #expect(slice.approvalTimeoutSec == 60)

        let onDisk = try JSONDecoder().decode(SettingsSlice.self, from: Data(contentsOf: h.settingsURL))
        #expect(onDisk.version == 2)
        #expect(onDisk.approvalTimeoutSec == 60)
    }

    @Test func testNewerVersionFileIsNotOverwritten() async throws {
        let paths = try makeTestPaths()
        let url = paths.appSupport.appendingPathComponent("settings.json")
        let original = Data("{\"version\": 99, \"approvalTimeoutSec\": 50}".utf8)
        try original.write(to: url)

        let h = try await startService(paths: paths)
        let snap = await h.hub.snapshot()
        #expect(snap["settings"]?.status == .error)
        #expect(snap["settings"]?.message == "settings.json is from a newer Ledge")
        #expect(snap["settings"]?.data == nil)
        #expect(try Data(contentsOf: url) == original)

        let error = await failure { _ = try await call(h, "settings.set", try jsonObject(SettingsDefaults.settings)) }
        #expect(error?.code == .invalidState)
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func testNoteSetWritesImmediatelyAndAtomically() async throws {
        let h = try await startService()
        let result = try await call(h, "note.set", ["text": "- ship it\nline 2"])
        #expect(result == Data("{}".utf8))
        #expect(try String(contentsOf: h.notesURL, encoding: .utf8) == "- ship it\nline 2")
        #expect(try decodeSlice(await h.hub.snapshot(), "note", as: NoteSlice.self).text == "- ship it\nline 2")
        let names = try FileManager.default.contentsOfDirectory(atPath: h.paths.appSupport.path)
        #expect(!names.contains { $0.contains("tmp") }, "no temp file may be left behind")
    }

    @Test func testNoteCapOneMiB() async throws {
        let h = try await startService()
        let limit = String(repeating: "a", count: 1_048_576)
        #expect(await failure { _ = try await call(h, "note.set", ["text": limit]) } == nil)
        let over = await failure { _ = try await call(h, "note.set", ["text": limit + "a"]) }
        #expect(over?.code == .badRequest)
        #expect(try decodeSlice(await h.hub.snapshot(), "note", as: NoteSlice.self).text == limit)
        #expect(try String(contentsOf: h.notesURL, encoding: .utf8) == limit)
    }

    @Test func testWriteFailureLeavesSliceUnchanged() async throws {
        let h = try await startService()
        _ = try await call(h, "note.set", ["text": "before"])
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: h.paths.appSupport.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: h.paths.appSupport.path) }

        let noteError = await failure { _ = try await call(h, "note.set", ["text": "after"]) }
        #expect(noteError?.code == .internal)
        var changed = SettingsDefaults.settings
        changed.approvalTimeoutSec = 30
        let settingsError = await failure { _ = try await call(h, "settings.set", try jsonObject(changed)) }
        #expect(settingsError?.code == .internal)

        #expect(try decodeSlice(await h.hub.snapshot(), "note", as: NoteSlice.self).text == "before")
        #expect(await h.hub.settings() == SettingsDefaults.settings)
    }

    @Test func testNotMyActionReturnsNil() async throws {
        let h = try await startService()
        #expect(try await h.service.handle(action: "claude.decide", params: Data("{}".utf8)) == nil)
    }

    @Test func testModesSetActive() async throws {
        let h = try await startService()
        _ = try await call(h, "modes.setActive", ["id": "study"])
        #expect(try decodeSlice(await h.hub.snapshot(), "modes", as: ModesSlice.self).active == "study")
        let unknown = await failure { _ = try await call(h, "modes.setActive", ["id": "nope"]) }
        #expect(unknown?.code == .badRequest)
        _ = try await call(h, "modes.setActive", [String: Any]())
        #expect(try decodeSlice(await h.hub.snapshot(), "modes", as: ModesSlice.self).active == nil)
    }

    @Test func testTimerStartSetsEndsAt() async throws {
        let clock = ManualClock()
        let h = try await startService(clock: clock)
        let origin = Int(clock.now().timeIntervalSince1970)
        _ = try await call(h, "timer.start", ["durationSec": 60])
        let timer = try decodeSlice(await h.hub.snapshot(), "timer", as: TimerSlice.self)
        #expect(timer.state == .running)
        #expect(timer.endsAt == origin + 60)
        #expect(timer.durationSec == 60)
        await h.service.stop()
    }

    @Test func testTimerPauseStoresRemainingAndResumeContinues() async throws {
        let clock = ManualClock()
        let h = try await startService(clock: clock)
        let origin = Int(clock.now().timeIntervalSince1970)
        _ = try await call(h, "timer.start", ["durationSec": 60])
        clock.advance(by: .seconds(10))
        _ = try await call(h, "timer.pause")
        var timer = try decodeSlice(await h.hub.snapshot(), "timer", as: TimerSlice.self)
        #expect(timer.state == .paused)
        #expect(timer.pausedRemainingSec == 50)
        #expect(timer.endsAt == nil)

        _ = try await call(h, "timer.start")
        timer = try decodeSlice(await h.hub.snapshot(), "timer", as: TimerSlice.self)
        #expect(timer.state == .running)
        #expect(timer.endsAt == origin + 60)
        await h.service.stop()
    }

    @Test func testTimerRejectsInvalidTransitionsAndDuration() async throws {
        let h = try await startService()
        #expect(await failure { _ = try await call(h, "timer.pause") }?.code == .invalidState)
        #expect(await failure { _ = try await call(h, "timer.start", ["durationSec": 0]) }?.code == .badRequest)
        _ = try await call(h, "timer.start", ["durationSec": 60])
        #expect(await failure { _ = try await call(h, "timer.start") }?.code == .invalidState)
        await h.service.stop()
    }

    @Test func testChosenTimerLengthSurvivesRestartStartAndReset() async throws {
        let h = try await startService()
        _ = try await call(h, "timer.reset", ["durationSec": 2700])
        let chosen = TimerSlice(durationSec: 2700, state: .idle)
        #expect(try decodeSlice(await h.hub.snapshot(), "timer", as: TimerSlice.self) == chosen)
        await h.service.stop()

        let again = try await startService(paths: h.paths)
        #expect(try decodeSlice(await again.hub.snapshot(), "timer", as: TimerSlice.self) == chosen)
        _ = try await call(again, "timer.start")
        #expect(try decodeSlice(await again.hub.snapshot(), "timer", as: TimerSlice.self).endsAt ==
                Int(again.clock.now().timeIntervalSince1970) + 2700)
        #expect(await failure { _ = try await call(again, "timer.reset", ["durationSec": 900]) }?.code == .invalidState)
        _ = try await call(again, "timer.pause")
        #expect(await failure { _ = try await call(again, "timer.reset", ["durationSec": 900]) }?.code == .invalidState)
        #expect(await snapshotState(again) == .paused)
        _ = try await call(again, "timer.reset")
        #expect(try decodeSlice(await again.hub.snapshot(), "timer", as: TimerSlice.self) == chosen)
    }

    @Test func testChosenTimerLengthBounds() async throws {
        let h = try await startService()
        for bad in [0, 59, 61, 10_801] {
            #expect(await failure { _ = try await call(h, "timer.reset", ["durationSec": bad]) }?.code == .badRequest)
        }
        for valid in [60, 10_800] {
            _ = try await call(h, "timer.reset", ["durationSec": valid])
            #expect(try decodeSlice(await h.hub.snapshot(), "timer", as: TimerSlice.self).durationSec == valid)
        }
    }

    @Test func testTimerResetReturnsToIdle() async throws {
        let h = try await startService()
        _ = try await call(h, "timer.start", ["durationSec": 60])
        _ = try await call(h, "timer.reset")
        let timer = try decodeSlice(await h.hub.snapshot(), "timer", as: TimerSlice.self)
        #expect(timer.state == .idle)
        #expect(timer.endsAt == nil)
        #expect(timer.pausedRemainingSec == nil)
        await h.service.stop()
    }

    @Test func testTimerPublishesDoneOnceAtExpiry() async throws {
        let clock = ManualClock()
        let h = try await startService(clock: clock)
        _ = try await call(h, "timer.start", ["durationSec": 60])
        await settle { clock.sleeperCount > 0 }
        clock.advance(by: .seconds(60))
        await settle { await snapshotState(h) == .done }
        #expect(await snapshotState(h) == .done)

        let rev = try #require(await h.hub.snapshot()["timer"]?.rev)
        clock.advance(by: .seconds(5))
        await settle { false }
        #expect(await h.hub.snapshot()["timer"]?.rev == rev, "done is published once")
        await h.service.stop()
    }

    @Test func testTimerRestoreAfterExpiryIsDone() async throws {
        let clock = ManualClock()
        let h = try await startService(clock: clock)
        _ = try await call(h, "timer.start", ["durationSec": 60])
        await h.service.stop()
        clock.advance(by: .seconds(120))
        let again = try await startService(paths: h.paths, clock: clock)
        #expect(await snapshotState(again) == .done)
        await again.service.stop()
    }

    // MARK: hostile input (security review)

    @Test func testLayoutRejectsExtremeIntegersWithoutTrapping() async throws {
        let h = try await startService()
        for index in 0..<4 {
            for extreme in [Int.max, Int.min] {
                var rect = [0, 0, 1, 1]
                rect[index] = extreme
                let error = await failure { _ = try await call(h, "layout.set", ["version": 1, "placed": ["clock": rect]]) }
                #expect(error?.code == .badRequest, "field \(index) = \(extreme) must be rejected")
            }
        }
        #expect(try decodeSlice(await h.hub.snapshot(), "layout", as: LayoutSlice.self) == SettingsDefaults.layout)
    }

    @Test func testTimerDurationBoundsAreEnforced() async throws {
        let h = try await startService()
        for bad in [Int.max, Int.min, -1, 0, 86_401] {
            let error = await failure { _ = try await call(h, "timer.start", ["durationSec": bad]) }
            #expect(error?.code == .badRequest, "durationSec \(bad) must be rejected")
        }
        #expect(try decodeSlice(await h.hub.snapshot(), "timer", as: TimerSlice.self).state == .idle)
        _ = try await call(h, "timer.start", ["durationSec": 86_400])
        #expect(try decodeSlice(await h.hub.snapshot(), "timer", as: TimerSlice.self).durationSec == 86_400)
        await h.service.stop()
    }

    @Test func testTimerDeadlineOverflowIsBadRequest() async throws {
        // A clock this close to Int.max makes `now + 86_400` overflow.
        let clock = ManualClock(start: Date(timeIntervalSince1970: 9.223372036854775e18))
        let h = try await startService(clock: clock)
        let error = await failure { _ = try await call(h, "timer.start", ["durationSec": 86_400]) }
        #expect(error?.code == .badRequest)
        #expect(try decodeSlice(await h.hub.snapshot(), "timer", as: TimerSlice.self).state == .idle)
    }

    @Test(arguments: [
        TimerSlice(durationSec: 60, state: .running, endsAt: Int.max),
        TimerSlice(durationSec: 60, state: .paused, pausedRemainingSec: Int.min),
        TimerSlice(durationSec: Int.max, state: .idle),
    ])
    func testOutOfRangeTimerFileRestoresIdle(_ stored: TimerSlice) async throws {
        let paths = try makeTestPaths()
        try JSONEncoder().encode(stored).write(to: paths.appSupport.appendingPathComponent("timer.json"))
        let h = try await startService(paths: paths)
        let timer = try decodeSlice(await h.hub.snapshot(), "timer", as: TimerSlice.self)
        #expect(timer.state == .idle)
        #expect(timer.durationSec == SettingsDefaults.timerDurationSec)
        #expect(timer.endsAt == nil)
        await h.service.stop()
    }

    @Test(arguments: ["{\"version\": -9223372036854775808}", "{\"version\": 0}", "{\"version\": 1e30}", "{\"version\": \"1\"}"])
    func testInvalidSettingsVersionIsRefusedWithoutHanging(_ body: String) async throws {
        let paths = try makeTestPaths()
        let url = paths.appSupport.appendingPathComponent("settings.json")
        try Data(body.utf8).write(to: url)
        let h = try await startService(paths: paths)
        #expect(await h.hub.snapshot()["settings"]?.status == .error)
        #expect(try Data(contentsOf: url) == Data(body.utf8))
    }
}

import Foundation
import Testing
import LedgeCore
@testable import LedgeMac

@Suite struct PowerActionsServiceTests {
    // MARK: keep awake

    @Test func testKeepAwakeOnCreatesOneAssertion() async throws {
        let h = PowerActionsHarness()
        #expect(try await h.call("power.keepAwake", #"{"on":true}"#) == Data("{}".utf8))
        _ = try await h.call("power.keepAwake", #"{"on":true}"#)
        #expect(h.assertions.created == ["Ledge keep awake"])
        #expect(await h.keepAwake.on == true)
    }

    @Test func testKeepAwakeOffReleases() async throws {
        let h = PowerActionsHarness()
        _ = try await h.call("power.keepAwake", #"{"on":true}"#)
        _ = try await h.call("power.keepAwake", #"{"on":false}"#)
        _ = try await h.call("power.keepAwake", #"{"on":false}"#)   // idempotent
        #expect(h.assertions.created.count == 1)
        #expect(h.assertions.released.count == 1)
        #expect(await h.keepAwake.on == false)
    }

    @Test func testStopReleasesAssertion() async throws {
        let h = PowerActionsHarness()
        _ = try await h.call("power.keepAwake", #"{"on":true}"#)
        await h.service.stop()
        #expect(h.assertions.released.count == 1)
        #expect(await h.keepAwake.on == false)
        await h.service.stop()   // second stop is a no-op
        #expect(h.assertions.released.count == 1)
    }

    @Test func testCreateFailureIsInternalAndStateStaysOff() async throws {
        let h = PowerActionsHarness()
        h.assertions.createError = PowerActionsTestError()
        let e = await macThrownError { try await h.call("power.keepAwake", #"{"on":true}"#) }
        #expect(e?.code == .internal)
        #expect(await h.keepAwake.on == false)
        h.assertions.createError = nil
        _ = try await h.call("power.keepAwake", #"{"on":true}"#)   // a later attempt can succeed
        #expect(await h.keepAwake.on == true)
    }

    @Test func testKeepAwakeBadParamsIsBadRequest() async throws {
        let h = PowerActionsHarness()
        let e = await macThrownError { try await h.call("power.keepAwake", #"{"on":"yes"}"#) }
        #expect(e?.code == .badRequest)
    }

    // MARK: pmset

    @Test func testDisplaySleepArgv() async throws {
        let h = PowerActionsHarness()
        #expect(try await h.call("display.sleep") == Data("{}".utf8))
        #expect(h.runner.calls.count == 1)
        #expect(h.runner.calls.first?.exe == "/usr/bin/pmset")
        #expect(h.runner.calls.first?.args == ["displaysleepnow"])
    }

    @Test func testSleepArgv() async throws {
        let h = PowerActionsHarness()
        _ = try await h.call("power.sleep")
        #expect(h.runner.calls.count == 1)
        #expect(h.runner.calls.first?.exe == "/usr/bin/pmset")
        #expect(h.runner.calls.first?.args == ["sleepnow"])
    }

    @Test func testPmsetNonZeroSurfacesStderrFirstLine() async throws {
        let runner = FakeCommandRunner { _, _ in CommandResult(status: 1, stderr: Data("pmset: boom\nsecond line\n".utf8)) }
        let h = PowerActionsHarness(runner: runner)
        let e = await macThrownError { try await h.call("power.sleep") }
        #expect(e?.code == .internal)
        #expect(e?.message.contains("pmset: boom") == true)
        #expect(e?.message.contains("second line") == false)
    }

    @Test func testPmsetTimeoutIsInternal() async throws {
        let runner = FakeCommandRunner { exe, _ in throw CommandError.timedOut(exe) }
        let h = PowerActionsHarness(runner: runner)
        let e = await macThrownError { try await h.call("display.sleep") }
        #expect(e?.code == .internal)
    }

    // MARK: lock

    @Test func testLockUsesFirstAvailableLocker() async throws {
        let missing = PowerActionsLockerFake(.sacLockScreen, available: false)
        let events = PowerActionsLockerFake(.systemEvents)
        let h = PowerActionsHarness(lockers: [missing, events])
        #expect(try await h.call("power.lock") == Data("{}".utf8))
        #expect(missing.locks == 0)
        #expect(events.locks == 1)

        let primary = PowerActionsLockerFake(.sacLockScreen)
        let secondary = PowerActionsLockerFake(.systemEvents)
        let h2 = PowerActionsHarness(lockers: [primary, secondary])
        _ = try await h2.call("power.lock")
        #expect(primary.locks == 1 && secondary.locks == 0)
    }

    @Test func testLockFallsBackWhenPrimaryThrows() async throws {
        let primary = PowerActionsLockerFake(.sacLockScreen, error: PowerActionsTestError())
        let fallback = PowerActionsLockerFake(.systemEvents)
        let h = PowerActionsHarness(lockers: [primary, fallback], accessibility: true)
        _ = try await h.call("power.lock")
        #expect(primary.locks == 1)
        #expect(fallback.locks == 1)
    }

    @Test func testLockFallbackWithoutAccessibilityIsUnsupported() async throws {
        let primary = PowerActionsLockerFake(.sacLockScreen, error: PowerActionsTestError())
        let fallback = PowerActionsLockerFake(.systemEvents)
        let h = PowerActionsHarness(lockers: [primary, fallback], accessibility: false)
        let e = await macThrownError { try await h.call("power.lock") }
        #expect(e?.code == .unsupported)
        #expect(e?.message == "Enable Accessibility to lock")
        #expect(fallback.locks == 0)   // the keystroke is never sent without Accessibility
    }

    @Test func testLockWithNoLockersIsUnsupported() async throws {
        let h = PowerActionsHarness(lockers: [])
        let e = await macThrownError { try await h.call("power.lock") }
        #expect(e?.code == .unsupported)
        let unavailable = PowerActionsHarness(lockers: [PowerActionsLockerFake(.sacLockScreen, available: false)])
        let e2 = await macThrownError { try await unavailable.call("power.lock") }
        #expect(e2?.code == .unsupported)
    }

    @Test func testLockFailureOfEveryLockerIsInternal() async throws {
        let only = PowerActionsLockerFake(.sacLockScreen, error: PowerActionsTestError())
        let h = PowerActionsHarness(lockers: [only])
        let e = await macThrownError { try await h.call("power.lock") }
        #expect(e?.code == .internal)
    }

    @Test func testSystemEventsLockerSendsControlCommandQ() async throws {
        let script = PowerActionsScriptFake()
        try await SystemEventsLocker(script: script).lock()
        let source = try #require(script.sources.first)
        #expect(source.contains("System Events"))
        #expect(source.contains(#"keystroke "q" using {control down, command down}"#))
    }

    @Test func testForeignActionsAreNil() async throws {
        let h = PowerActionsHarness()
        #expect(try await h.call("audio.setVolume", #"{"value":0.2}"#) == nil)
        #expect(try await h.call("display.setBrightness", #"{"value":0.2}"#) == nil)
        #expect(h.runner.calls.isEmpty)
    }
}

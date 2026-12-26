import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct FocusServiceTests {
    @Test func testListArgvAndTimeout() async throws {
        let h = try FocusHarness()
        await h.start()
        _ = await h.slice()
        await h.service.stop()

        let call = try #require(h.runner.listCalls.first)
        #expect(call.exe == "/usr/bin/shortcuts")
        #expect(call.args == ["list"])
        #expect(call.timeout == 10)
    }

    @Test func testRunArgvForOnAndOff() async throws {
        let h = try FocusHarness()
        await h.start()
        _ = await h.slice()

        #expect(try await h.call("focus.set", #"{"on":true}"#) == Data("{}".utf8))
        #expect(try await h.call("focus.set", #"{"on":false}"#) == Data("{}".utf8))
        await h.service.stop()

        #expect(h.runner.runCalls.count == 2)
        #expect(h.runner.runCalls[0] == FocusRunnerFake.Call(exe: "/usr/bin/shortcuts", args: ["run", "Ledge On"], timeout: 10))
        #expect(h.runner.runCalls[1] == FocusRunnerFake.Call(exe: "/usr/bin/shortcuts", args: ["run", "Ledge Off"], timeout: 10))
    }

    @Test func testListParsingTrimsAndHandlesSpacesAndUnicode() async throws {
        let h = try FocusHarness(
            onShortcut: "Deep Work 🎧",
            offShortcut: "Work Off ☀️"
        )
        h.runner.setListRawStdout("\n  Deep Work 🎧  \n\n  Other Shortcut \r\nWork Off ☀️\n  \n")
        await h.start()
        let env = await h.slice()
        await h.service.stop()

        #expect(env?.status == .ok)
        #expect(env?.decoded(FocusSlice.self) == FocusSlice(supported: true, on: nil))
    }

    @Test func testSupportedRequiresBothNamesConfiguredAndListed() async throws {
        let h = try FocusHarness(
            listedShortcuts: ["Ledge On"],
            onShortcut: "Ledge On",
            offShortcut: "Ledge Off"
        )
        await h.start()
        let env = await h.slice()
        await h.service.stop()

        #expect(env?.status == .unavailable)
        #expect(env?.message == "Set Focus shortcut names in Settings on the Mac")
        #expect(env?.decoded(FocusSlice.self) == FocusSlice(supported: false, on: nil))
    }

    @Test func testUnsupportedWhenNamesMissing() async throws {
        let h = try FocusHarness(onShortcut: nil, offShortcut: "")
        await h.start()
        let env = await h.slice()

        #expect(env?.status == .unavailable)
        #expect(env?.message == "Set Focus shortcut names in Settings on the Mac")
        #expect(env?.decoded(FocusSlice.self) == FocusSlice(supported: false, on: nil))

        let err = await macThrownError { try await h.call("focus.set", #"{"on":true}"#) }
        await h.service.stop()
        #expect(err?.code == .unsupported)
        #expect(h.runner.runCalls.isEmpty)
    }

    @Test func testUnsupportedWhenNameNotInList() async throws {
        let h = try FocusHarness(
            listedShortcuts: ["Ledge On", "Something Else"],
            onShortcut: "Ledge On",
            offShortcut: "Ledge Off"
        )
        await h.start()
        let env = await h.slice()

        #expect(env?.status == .unavailable)
        #expect(env?.decoded(FocusSlice.self) == FocusSlice(supported: false, on: nil))

        let err = await macThrownError { try await h.call("focus.set", #"{"on":true}"#) }
        await h.service.stop()
        #expect(err?.code == .unsupported)
        #expect(h.runner.runCalls.isEmpty)
    }

    @Test func testOnIsNilBeforeFirstSet() async throws {
        let h = try FocusHarness()
        await h.start()
        let slice = await h.focus()
        await h.service.stop()

        #expect(slice == FocusSlice(supported: true, on: nil))
    }

    @Test func testOnOptimisticAfterSuccessfulRun() async throws {
        let h = try FocusHarness()
        await h.start()
        _ = await h.slice()

        _ = try await h.call("focus.set", #"{"on":true}"#)
        let sliceOn = await h.focus { ($0.decoded(FocusSlice.self)?.on) == true }
        #expect(sliceOn == FocusSlice(supported: true, on: true))

        _ = try await h.call("focus.set", #"{"on":false}"#)
        let sliceOff = await h.focus { ($0.decoded(FocusSlice.self)?.on) == false }
        await h.service.stop()
        #expect(sliceOff == FocusSlice(supported: true, on: false))
    }

    @Test func testOnUnchangedAfterFailure() async throws {
        let h = try FocusHarness()
        await h.start()
        _ = await h.slice()

        _ = try await h.call("focus.set", #"{"on":true}"#)
        let before = await h.focus { $0.decoded(FocusSlice.self)?.on == true }
        #expect(before?.on == true)

        h.runner.setRunHandler { _, _, _ in
            CommandResult(status: 1, stderr: Data("Error: Couldn't find shortcut\n".utf8))
        }
        let err = await macThrownError { try await h.call("focus.set", #"{"on":false}"#) }
        await h.service.stop()

        #expect(err?.code == .internal)
        let after = await h.hub.snapshot()["focus"]?.decoded(FocusSlice.self)
        #expect(after?.on == true)
    }

    @Test func testRunnerFailureSurfacesStderrFirstLine() async throws {
        let h = try FocusHarness()
        await h.start()
        _ = await h.slice()

        h.runner.setRunHandler { _, _, _ in
            CommandResult(status: 1, stderr: Data("Error: Couldn't find shortcut\nusage: shortcuts run\n".utf8))
        }
        let err = await macThrownError { try await h.call("focus.set", #"{"on":true}"#) }
        await h.service.stop()

        #expect(err?.code == .internal)
        #expect(err?.message == "Error: Couldn't find shortcut")
    }

    @Test func testTimeoutIsUnavailable() async throws {
        let h = try FocusHarness()
        await h.start()
        _ = await h.slice()

        h.runner.setRunHandler { exe, _, _ in throw CommandError.timedOut(exe) }
        let err = await macThrownError { try await h.call("focus.set", #"{"on":true}"#) }
        await h.service.stop()

        #expect(err?.code == .unavailable)
        #expect(err?.message == "Shortcut timed out after 10 s")
    }

    @Test func testListFailureIsUnavailableWithStderr() async throws {
        let h = try FocusHarness()
        h.runner.setListHandler { _, _, _ in
            CommandResult(status: 1, stderr: Data("shortcuts daemon down\ndetails here\n".utf8))
        }
        await h.start()
        let env = await h.slice()
        await h.service.stop()

        #expect(env?.status == .unavailable)
        #expect(env?.message == "shortcuts daemon down")
        #expect(env?.decoded(FocusSlice.self) == FocusSlice(supported: false, on: nil))
    }

    @Test func testStatePreferredWhenReaderReturnsValue() async throws {
        let h = try FocusHarness(stateValue: true)
        await h.start()
        let initial = await h.focus()
        #expect(initial == FocusSlice(supported: true, on: true))

        // Even after focus.set(on: false), state reader returning true takes precedence.
        _ = try await h.call("focus.set", #"{"on":false}"#)
        let afterSet = await h.hub.snapshot()["focus"]?.decoded(FocusSlice.self)
        await h.service.stop()
        #expect(afterSet == FocusSlice(supported: true, on: true))
    }

    @Test func testSixtySecondTickRefreshesSupported() async throws {
        let h = try FocusHarness(listedShortcuts: ["Ledge On"])
        await h.start()
        let first = await h.slice()
        #expect(first?.status == .unavailable)

        await h.waitForSleepers()
        h.runner.setListOutput(["Ledge On", "Ledge Off"])
        h.clock.advance(by: .seconds(60))

        let refreshed = await h.slice { $0.status == .ok }
        await h.service.stop()
        #expect(refreshed?.status == .ok)
        #expect(refreshed?.decoded(FocusSlice.self) == FocusSlice(supported: true, on: nil))
    }

    @Test func testBadParamsIsBadRequest() async throws {
        let h = try FocusHarness()
        let err = await macThrownError { try await h.call("focus.set", #"{"on":"yes"}"#) }
        #expect(err?.code == .badRequest)
    }

    @Test func testForeignActionReturnsNil() async throws {
        let h = try FocusHarness()
        #expect(try await h.call("dictate.start") == nil)
        #expect(try await h.call("audio.setVolume", #"{"value":0.5}"#) == nil)
    }

    @Test func testSettingsChangeRefreshesSupported() async throws {
        let h = try FocusHarness(listedShortcuts: ["Ledge On", "Ledge Off"], onShortcut: nil, offShortcut: nil)
        await h.start()
        let initial = await h.slice()
        #expect(initial?.status == .unavailable)

        h.settings.onShortcut = "Ledge On"
        h.settings.offShortcut = "Ledge Off"
        var updated = await h.hub.settings()
        updated.focus = SettingsFocus(onShortcut: "Ledge On", offShortcut: "Ledge Off")
        await h.hub.updateSettings(updated)

        let after = await h.slice { $0.status == .ok }
        await h.service.stop()
        #expect(after?.status == .ok)
    }

    @Test func testStopCancelsRefreshLoop() async throws {
        let h = try FocusHarness()
        await h.start()
        _ = await h.slice()
        await h.waitForSleepers()
        let countBeforeStop = h.runner.listCalls.count

        await h.service.stop()
        h.clock.advance(by: .seconds(120))
        try? await Task.sleep(for: .milliseconds(20))
        #expect(h.runner.listCalls.count == countBeforeStop)
    }
}

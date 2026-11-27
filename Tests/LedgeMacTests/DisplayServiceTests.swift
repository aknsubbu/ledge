import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct DisplayServiceTests {
    @Test func testBrightnessPublishedAsFraction() async throws {
        let h = try DisplayHarness()
        h.fake.value = 0.62
        await h.start()
        let env = try #require(await h.slice())
        #expect(env.status == .ok)
        let s = try #require(env.decoded(DisplaySlice.self))
        #expect(s.brightness == 0.62)
        #expect(s.builtIn == true)
        #expect(s.keepAwake == false)
        await h.service.stop()
    }

    @Test func testMissingPrivateSymbolPublishesNilBrightnessStatusOk() async throws {
        let h = try DisplayHarness()
        h.fake.isAvailable = false
        h.fake.hasBuiltInDisplay = true
        await h.start()
        let env = try #require(await h.slice())
        #expect(env.status == .ok)
        let s = try #require(env.decoded(DisplaySlice.self))
        #expect(s.brightness == nil)
        #expect(s.builtIn == true)
        await h.service.stop()
    }

    @Test func testSetBrightnessWithoutSymbolIsUnsupported() async throws {
        let h = try DisplayHarness()
        h.fake.isAvailable = false
        await h.start()
        _ = await h.display()
        let e = await macThrownError { try await h.call("display.setBrightness", #"{"value":0.4}"#) }
        #expect(e?.code == .unsupported)
        #expect(h.fake.writes.isEmpty)
        await h.service.stop()
    }

    /// P3: with the lid closed there is no built-in display (the normal case on this Mac). Not an error for the slice,
    /// but the action is a typed `unavailable`, and no write ever happens.
    @Test func testNoBuiltInDisplayReportsBuiltInFalse() async throws {
        let h = try DisplayHarness()
        h.fake.hasBuiltInDisplay = false
        await h.start()
        let env = try #require(await h.slice())
        #expect(env.status == .ok)
        let s = try #require(env.decoded(DisplaySlice.self))
        #expect(s.builtIn == false)
        #expect(s.brightness == nil)
        if case .object(let o)? = env.data { #expect(o["brightness"] == nil) } else { Issue.record("expected object data") }
        let e = await macThrownError { try await h.call("display.setBrightness", #"{"value":0.4}"#) }
        #expect(e?.code == .unavailable)
        #expect(h.fake.writes.isEmpty)
        await h.service.stop()
    }

    @Test func testSetBrightnessClampsAndCoalesces() async throws {
        let h = try DisplayHarness()
        await h.start()
        _ = await h.display()
        _ = try await h.call("display.setBrightness", #"{"value":1.7}"#)
        #expect(h.fake.writes.map(\.value) == [1.0])
        // Ten calls at one instant: only the leading write goes through now, the last value lands after 50 ms.
        for i in 1...10 { _ = try await h.call("display.setBrightness", #"{"value":0.\#(i)}"#) }
        #expect(h.fake.writes.count == 1)
        let landed = await macDrive(h.clock) { h.fake.writes.count == 2 }
        #expect(landed)
        #expect(h.fake.writes.map(\.value) == [1.0, 0.10])
        #expect(h.fake.writes[1].at.timeIntervalSince(h.fake.writes[0].at) >= 0.0499)
        h.clock.advance(by: .milliseconds(100))
        _ = try await h.call("display.setBrightness", #"{"value":-0.5}"#)
        #expect(h.fake.writes.last?.value == 0.0)
        await h.service.stop()
    }

    @Test func testSetBrightnessBadParamsAndFailedWrite() async throws {
        let h = try DisplayHarness()
        await h.start()
        _ = await h.display()
        let bad = await macThrownError { try await h.call("display.setBrightness", #"{"value":"x"}"#) }
        #expect(bad?.code == .badRequest)
        h.fake.setResult = false
        let failed = await macThrownError { try await h.call("display.setBrightness", #"{"value":0.3}"#) }
        #expect(failed?.code == .internal)
        await h.service.stop()
    }

    @Test func testBrightnessPollsEveryFiveSeconds() async throws {
        let h = try DisplayHarness()
        h.fake.value = 0.4
        await h.start()
        #expect(await h.display()?.brightness == 0.4)
        h.fake.value = 0.9   // changed outside Ledge (keyboard keys)
        while h.clock.sleeperCount == 0 { try await Task.sleep(for: .milliseconds(5)) }
        h.clock.advance(by: .seconds(5))
        #expect(await h.display { $0.decoded(DisplaySlice.self)?.brightness == 0.9 }?.brightness == 0.9)
        await h.service.stop()
    }

    @Test func testKeepAwakeStatePropagatesToDisplaySlice() async throws {
        let h = try DisplayHarness()
        await h.start()
        #expect(await h.display()?.keepAwake == false)
        await h.keepAwake.set(true)
        #expect(await h.display { $0.decoded(DisplaySlice.self)?.keepAwake == true }?.keepAwake == true)
        await h.keepAwake.set(false)
        #expect(await h.display { $0.decoded(DisplaySlice.self)?.keepAwake == false }?.keepAwake == false)
        await h.service.stop()
    }

    @Test func testDisplayServiceIgnoresDisplaySleep() async throws {
        let h = try DisplayHarness()
        await h.start()
        #expect(try await h.call("display.sleep") == nil)
        #expect(try await h.call("audio.setVolume", #"{"value":0.1}"#) == nil)
        await h.service.stop()
    }
}

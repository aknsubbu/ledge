import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct AudioServiceTests {
    // MARK: volume

    @Test func testSetVolumeClamps() async throws {
        let h = try AudioHarness()
        await h.start()
        _ = await h.audio()
        _ = try await h.call("audio.setVolume", #"{"value":1.7}"#)
        #expect(h.fake.volumeWrites.map(\.value) == [1.0])
        h.clock.advance(by: .milliseconds(60))
        _ = try await h.call("audio.setVolume", #"{"value":-0.2}"#)
        #expect(h.fake.volumeWrites.map(\.value) == [1.0, 0.0])
        await h.service.stop()
    }

    @Test func testNaNAndNonNumericVolumeAreRejected() async throws {
        #expect(clampUnit(.nan) == nil)
        #expect(clampUnit(.infinity) == nil)
        #expect(clampUnit(0.4) == 0.4)
        let h = try AudioHarness()
        await h.start()
        let e = await macThrownError { try await h.call("audio.setVolume", #"{"value":"nan"}"#) }
        #expect(e?.code == .badRequest)
        #expect(h.fake.volumeWrites.isEmpty)
        await h.service.stop()
    }

    @Test func testSetVolumeCoalescesToTwentyPerSecond() async throws {
        let h = try AudioHarness()
        await h.start()
        _ = await h.audio()
        for i in 0..<100 {
            _ = try await h.call("audio.setVolume", #"{"value":\#(Double(i) / 100)}"#)
            h.clock.advance(by: .milliseconds(10))
        }
        let landed = await macDrive(h.clock) { h.fake.volumeWrites.last?.value == 0.99 }
        let writes = h.fake.volumeWrites
        #expect(landed)
        #expect(writes.count <= 21)
        #expect(writes.last?.value == 0.99)
        for (a, b) in zip(writes, writes.dropFirst()) {
            #expect(b.at.timeIntervalSince(a.at) >= 0.0499)
        }
        await h.service.stop()
    }

    @Test func testMuteOutputRoundTrip() async throws {
        let h = try AudioHarness()
        await h.start()
        _ = await h.audio()
        _ = try await h.call("audio.setMuted", #"{"muted":true}"#)
        #expect(h.fake.outputMuteWrites == [true])
        #expect(await h.audio { $0.decoded(AudioSlice.self)?.outputMuted == true }?.outputMuted == true)
        _ = try await h.call("audio.setMuted", #"{"muted":false}"#)
        #expect(await h.audio { $0.decoded(AudioSlice.self)?.outputMuted == false }?.outputMuted == false)
        await h.service.stop()
    }

    // MARK: input mute

    @Test func testInputMuteUsesNativeMuteWhenSettable() async throws {
        let h = try AudioHarness()
        h.fake.support = .settable
        await h.start()
        _ = await h.audio()
        _ = try await h.call("audio.setInputMuted", #"{"muted":true}"#)
        #expect(h.fake.inputMuteWrites == [true])
        #expect(h.fake.inputVolumeWrites.isEmpty)
        #expect(await h.audio { $0.decoded(AudioSlice.self)?.inputMuted == true }?.inputMuted == true)
        await h.service.stop()
    }

    @Test func testInputMuteFallsBackToVolumeZeroAndRestores() async throws {
        let h = try AudioHarness()
        h.fake.support = .volumeOnly
        h.fake.inputVolumeValue = 0.62
        await h.start()
        #expect(await h.audio()?.inputMuted == false)
        _ = try await h.call("audio.setInputMuted", #"{"muted":true}"#)
        #expect(h.fake.inputVolumeWrites == [0.0])
        #expect(h.fake.inputMuteWrites.isEmpty)
        #expect(await h.audio { $0.decoded(AudioSlice.self)?.inputMuted == true }?.inputMuted == true)
        _ = try await h.call("audio.setInputMuted", #"{"muted":false}"#)
        #expect(h.fake.inputVolumeWrites == [0.0, 0.62])
        #expect(await h.audio { $0.decoded(AudioSlice.self)?.inputMuted == false }?.inputMuted == false)
        await h.service.stop()
    }

    @Test func testInputMuteFallbackFromZeroRestoresDefault075() async throws {
        let h = try AudioHarness()
        h.fake.support = .volumeOnly
        h.fake.inputVolumeValue = 0.0
        await h.start()
        #expect(await h.audio()?.inputMuted == true)
        _ = try await h.call("audio.setInputMuted", #"{"muted":true}"#)
        _ = try await h.call("audio.setInputMuted", #"{"muted":false}"#)
        #expect(h.fake.inputVolumeWrites == [0.0, 0.75])
        await h.service.stop()
    }

    @Test func testInputMuteUnsupportedPublishesNilAndActionIsUnsupported() async throws {
        let h = try AudioHarness()
        h.fake.support = .none
        await h.start()
        let s = try #require(await h.audio())
        #expect(s.inputMuted == nil)
        let e = await macThrownError { try await h.call("audio.setInputMuted", #"{"muted":true}"#) }
        #expect(e?.code == .unsupported)
        #expect(h.fake.inputMuteWrites.isEmpty && h.fake.inputVolumeWrites.isEmpty)
        await h.service.stop()
    }

    // MARK: outputs

    private static let fixture: [AudioDevice] = [
        AudioDevice(id: "uid-speakers", name: "Speakers", transport: .builtIn, hasOutput: true),
        AudioDevice(id: "uid-usb", name: "USB DAC", transport: .usb, hasOutput: true),
        AudioDevice(id: "uid-airpods", name: "AirPods", transport: .bluetooth, hasOutput: true),
        AudioDevice(id: "uid-aggregate", name: "Aggregate", transport: .aggregate, hasOutput: true),
        AudioDevice(id: "uid-virtual", name: "Virtual", transport: .virtual, hasOutput: true),
        AudioDevice(id: "uid-unknown", name: "Mystery", transport: .unknown, hasOutput: true),
        AudioDevice(id: "uid-mic", name: "USB Mic", transport: .usb, hasOutput: false),
    ]

    @Test func testOutputListExcludesAggregateVirtualUnknownAndInputOnly() async throws {
        let h = try AudioHarness()
        h.fake.devices = Self.fixture
        await h.start()
        let s = try #require(await h.audio())
        #expect(s.outputs.map(\.id) == ["uid-speakers", "uid-usb", "uid-airpods"])
        #expect(s.outputs.map(\.active) == [true, false, false])
        await h.service.stop()
    }

    @Test func testSetOutputUnknownOrExcludedIdIsNotFound() async throws {
        let h = try AudioHarness()
        h.fake.devices = Self.fixture
        await h.start()
        _ = await h.audio()
        for id in ["uid-aggregate", "uid-mic", "uid-nope"] {
            let e = await macThrownError { try await h.call("audio.setOutput", #"{"id":"\#(id)"}"#) }
            #expect(e?.code == .notFound)
        }
        #expect(h.fake.defaultWrites.isEmpty)
        await h.service.stop()
    }

    @Test func testSetOutputSwitchesDefaultAndRepublishes() async throws {
        let h = try AudioHarness()
        h.fake.devices = Self.fixture
        await h.start()
        _ = await h.audio()
        _ = try await h.call("audio.setOutput", #"{"id":"uid-usb"}"#)
        #expect(h.fake.defaultWrites == ["uid-usb"])
        let s = await h.audio { $0.decoded(AudioSlice.self)?.outputs.first(where: { $0.id == "uid-usb" })?.active == true }
        #expect(s?.outputs.map(\.active) == [false, true, false])
        await h.service.stop()
    }

    @Test func testPropertyChangePushesNewSlice() async throws {
        let h = try AudioHarness()
        await h.start()
        #expect(await h.audio()?.outputVolume == 0.5)
        h.fake.volume = 0.3
        h.fake.emitChange()
        #expect(await h.audio { $0.decoded(AudioSlice.self)?.outputVolume == 0.3 }?.outputVolume == 0.3)
        await h.service.stop()
    }

    // MARK: absent hardware

    @Test func testNoOutputDevicePublishesUnavailable() async throws {
        let h = try AudioHarness()
        h.fake.devices = []
        h.fake.defaultID = nil
        await h.start()
        let env = try #require(await h.slice())
        #expect(env.status == .unavailable)
        #expect(env.message?.isEmpty == false)
        #expect(env.data == nil)
        await h.service.stop()
    }

    /// Resolution 5 supersedes the W3 body: HDMI/DisplayPort outputs have no software volume; the slice stays ok.
    @Test func testOutputWithoutVolumeControlPublishesOkWithNilVolume() async throws {
        let h = try AudioHarness()
        h.fake.volume = nil
        h.fake.muted = nil
        await h.start()
        let env = try #require(await h.slice())
        #expect(env.status == .ok)
        let s = try #require(env.decoded(AudioSlice.self))
        #expect(s.outputVolume == nil && s.outputMuted == nil)
        #expect(s.outputs.count == 1)
        for (action, json) in [("audio.setVolume", #"{"value":0.4}"#), ("audio.setMuted", #"{"muted":true}"#)] {
            let e = await macThrownError { try await h.call(action, json) }
            #expect(e?.code == .unsupported)
        }
        #expect(h.fake.volumeWrites.isEmpty && h.fake.outputMuteWrites.isEmpty)
        await h.service.stop()
    }

    @Test func testSuccessIsEmptyObjectAndForeignActionsAreNil() async throws {
        let h = try AudioHarness()
        await h.start()
        _ = await h.audio()
        #expect(try await h.call("audio.setMuted", #"{"muted":true}"#) == Data("{}".utf8))
        #expect(try await h.call("display.setBrightness", #"{"value":0.5}"#) == nil)
        await h.service.stop()
    }
}

import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct DictationServiceTests {
    @Test func testStartStopReturnsFinalText() async throws {
        let h = try DictationHarness()
        await h.startService()

        #expect(try await h.call("dictate.start") == Data("{}".utf8))
        h.transcriber.emit("hello")
        h.transcriber.emit("  hello world \n")

        let data = try await h.call("dictate.stop")
        let result = try h.decodeStop(data)
        await h.service.stop()

        #expect(result == DictateStopResult(text: "hello world"))
    }

    @Test func testStartWhileListeningIsInvalidState() async throws {
        let h = try DictationHarness()
        await h.startService()
        _ = try await h.call("dictate.start")

        let err = await macThrownError { try await h.call("dictate.start") }
        await h.service.stop()
        #expect(err?.code == .invalidState)
    }

    @Test func testStopWhenIdleIsInvalidState() async throws {
        let h = try DictationHarness()
        await h.startService()

        let err = await macThrownError { try await h.call("dictate.stop") }
        await h.service.stop()
        #expect(err?.code == .invalidState)
    }

    @Test func testNotDeterminedIsUnavailable() async throws {
        let h = try DictationHarness()
        h.transcriber.auth = .notDetermined
        await h.startService()

        let err = await macThrownError { try await h.call("dictate.start") }
        await h.service.stop()
        #expect(err?.code == .unavailable)
        #expect(err?.message == "Grant Microphone and Speech access")
        #expect(h.transcriber.startCount == 0)
    }

    @Test func testDeniedMicrophoneNamesMicrophone() async throws {
        let h = try DictationHarness()
        h.transcriber.auth = .deniedMicrophone
        await h.startService()

        let err = await macThrownError { try await h.call("dictate.start") }
        await h.service.stop()
        #expect(err?.code == .denied)
        #expect(err?.message.contains("Microphone") == true)
        #expect(h.transcriber.startCount == 0)
    }

    @Test func testDeniedSpeechNamesSpeech() async throws {
        let h = try DictationHarness()
        h.transcriber.auth = .deniedSpeech
        await h.startService()

        let err = await macThrownError { try await h.call("dictate.start") }
        await h.service.stop()
        #expect(err?.code == .denied)
        #expect(err?.message.contains("Speech Recognition") == true)
        #expect(h.transcriber.startCount == 0)
    }

    @Test func testOnDeviceUnavailableIsUnavailableAndNeverStarts() async throws {
        let h = try DictationHarness()
        h.transcriber.onDeviceAvailable = false
        await h.startService()

        let err = await macThrownError { try await h.call("dictate.start") }
        await h.service.stop()
        #expect(err?.code == .unavailable)
        #expect(err?.message == "On-device dictation is unavailable for this language")
        #expect(h.transcriber.startCount == 0)
    }

    @Test func testAutoStopAfter60sKeepsTextForStop() async throws {
        let h = try DictationHarness()
        await h.startService()
        _ = try await h.call("dictate.start")
        await h.waitForSleepers()

        h.transcriber.emit("kept after timeout")
        // Give stream consumer a moment to observe the emitted partial before timer fires.
        _ = await h.waitUntil { await h.service.latestPartialForTesting == "kept after timeout" }

        h.clock.advance(by: .seconds(DictationService.maxSeconds))
        let stopped = await h.waitUntil { h.transcriber.stopCount == 1 }
        #expect(stopped)

        let res = try h.decodeStop(try await h.call("dictate.stop"))
        #expect(res == DictateStopResult(text: "kept after timeout"))

        // Now idle: a second stop throws invalidState.
        let second = await macThrownError { try await h.call("dictate.stop") }
        await h.service.stop()
        #expect(second?.code == .invalidState)
    }

    @Test func testStreamErrorThenStopIsInternalThenIdle() async throws {
        let h = try DictationHarness()
        await h.startService()
        _ = try await h.call("dictate.start")
        await h.waitForSleepers()

        h.transcriber.failStream(DictationTestError("audio engine interrupted"))
        let settled = await h.waitUntil { await h.service.isFailedForTesting }
        #expect(settled)

        let err = await macThrownError { try await h.call("dictate.stop") }
        #expect(err?.code == .internal)
        #expect(err?.message.contains("audio engine interrupted") == true)

        // Now idle: next stop is invalidState.
        let second = await macThrownError { try await h.call("dictate.stop") }
        await h.service.stop()
        #expect(second?.code == .invalidState)
    }

    @Test func testStopCancelsTranscriber() async throws {
        let h = try DictationHarness()
        await h.startService()
        _ = try await h.call("dictate.start")
        #expect(h.transcriber.stopCount == 0)

        _ = try await h.call("dictate.stop")
        await h.service.stop()
        #expect(h.transcriber.stopCount == 1)
    }

    @Test func testForeignActionReturnsNil() async throws {
        let h = try DictationHarness()
        #expect(try await h.call("focus.set", #"{"on":true}"#) == nil)
    }

    @Test func testServiceStopWhileListeningStopsTranscriber() async throws {
        let h = try DictationHarness()
        await h.startService()
        _ = try await h.call("dictate.start")
        #expect(h.transcriber.stopCount == 0)

        await h.service.stop()
        #expect(h.transcriber.stopCount == 1)
        let err = await macThrownError { try await h.call("dictate.stop") }
        #expect(err?.code == .invalidState)
    }
}

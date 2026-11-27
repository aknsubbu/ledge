import Foundation
import Testing
@testable import LedgeMac

/// Real CoreAudio. These change system audio state briefly and restore it in `defer`; they run only with
/// `LEDGE_LIVE_TESTS=1 swift test --filter AudioLiveTests` and only when a human opts in.
@Suite struct AudioLiveTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
    func testLiveVolumeRoundTrip() throws {
        let audio = CoreAudioController()
        guard let original = try audio.outputVolume() else { return }   // HDMI/DisplayPort output: nothing to test
        defer { try? audio.setOutputVolume(original) }
        let target = min(1, max(0, original - 0.01))
        try audio.setOutputVolume(target)
        let back = try #require(try audio.outputVolume())
        #expect(abs(back - target) <= 0.02)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
    func testLiveInputMuteRoundTrip() throws {
        let audio = CoreAudioController()
        switch audio.inputMuteSupport() {
        case .settable:
            let original = try #require(try audio.inputMuted())
            defer { try? audio.setInputMuted(original) }
            try audio.setInputMuted(!original)
            #expect(try audio.inputMuted() == !original)
        case .volumeOnly:
            let original = try #require(try audio.inputVolume())
            defer { try? audio.setInputVolume(original) }
            try audio.setInputVolume(0)
            #expect(try audio.inputVolume() == 0)
        case .none:
            return
        }
    }
}

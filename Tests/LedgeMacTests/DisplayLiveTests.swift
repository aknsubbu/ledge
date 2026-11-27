import Foundation
import Testing
@testable import LedgeMac

/// Real DisplayServices, READ ONLY: this suite never writes brightness. Setting and restoring is a manual,
/// lid-open check (P3). Run with `LEDGE_LIVE_TESTS=1 swift test --filter DisplayLiveTests`.
@Suite struct DisplayLiveTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
    func testLiveBrightnessReadOnly() {
        let real = DisplayServicesBrightness()
        guard real.hasBuiltInDisplay, real.isAvailable else {
            #expect(real.brightness() == nil)   // clamshell: no built-in display, so no value, and no crash
            return
        }
        if let v = real.brightness() { #expect((0...1).contains(v)) }
    }
}

import Foundation
import Testing
import LedgeCore
@testable import LedgeMac

/// Real IOKit assertion. Never sleeps the Mac, never sleeps the display, never locks the screen.
/// Run with `LEDGE_LIVE_TESTS=1 swift test --filter PowerActionsLiveTests`.
@Suite struct PowerActionsLiveTests {
    private func assertionsDump() async throws -> String {
        let r = try await ProcessCommandRunner().run("/usr/bin/pmset", ["-g", "assertions"], timeout: 5)
        return String(decoding: r.stdout, as: UTF8.self)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
    func testLiveKeepAwakeAppearsInPmsetAndIsReleased() async throws {
        let service = PowerActionsService(assertions: IOKitAssertions(), lockers: [], accessibilityTrusted: { false },
                                          runner: FakeCommandRunner(), keepAwake: KeepAwakeState())
        do {
            _ = try await service.handle(action: "power.keepAwake", params: Data(#"{"on":true}"#.utf8))
            #expect(try await assertionsDump().contains("Ledge keep awake"))
        } catch {
            await service.stop()
            throw error
        }
        await service.stop()
        #expect(try await assertionsDump().contains("Ledge keep awake") == false)
    }
}

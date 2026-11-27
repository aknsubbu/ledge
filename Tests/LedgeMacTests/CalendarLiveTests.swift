import EventKit
import Foundation
import Testing
@testable import LedgeMac

/// Real EventKit, read-only: compares authorization status only. Never requests access, never reads
/// events or reminders. Run with `LEDGE_LIVE_TESTS=1 swift test --filter CalendarLiveTests`.
@Suite struct CalendarLiveTests {
    private static func expected(_ s: EKAuthorizationStatus) -> CalAuth {
        switch s {
        case .fullAccess: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
    func testLiveAuthorizationMatchesEventKit() {
        let state = EventKitStoreAdapter().authorization()
        #expect(state.events == Self.expected(EKEventStore.authorizationStatus(for: .event)))
        #expect(state.reminders == Self.expected(EKEventStore.authorizationStatus(for: .reminder)))
    }
}

import Foundation
import LedgeProto

protocol PermissionQuerying: Sendable {
    /// Reads the current authorization without causing an OS prompt.
    func state(of kind: PermissionKind) async -> PermissionState
    /// Returns whether this kind's native permission request was initiated.
    func request(_ kind: PermissionKind) async -> Bool
}

enum PermissionPane {
    static func url(for kind: PermissionKind) -> URL {
        let pane: String
        switch kind {
        case .calendars: pane = "Calendars"
        case .reminders: pane = "Reminders"
        case .accessibility: pane = "Accessibility"
        case .screenRecording: pane = "ScreenCapture"
        case .automationTerminal: pane = "Automation"
        case .microphone: pane = "Microphone"
        case .speech: pane = "SpeechRecognition"
        case .location: pane = "LocationServices"
        case .notifications:
            return URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!
    }
}

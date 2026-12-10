import AppKit
import AVFoundation
import CoreLocation
import EventKit
import LedgeProto
import Speech
import UserNotifications

struct SystemPermissionQuery: PermissionQuerying {
    @MainActor private static let locationManager = CLLocationManager()

    func state(of kind: PermissionKind) async -> PermissionState {
        switch kind {
        case .calendars:
            return Self.eventState(.event)
        case .reminders:
            return Self.eventState(.reminder)
        case .accessibility:
            return AXIsProcessTrusted() ? .granted : .unknown
        case .screenRecording:
            return CGPreflightScreenCaptureAccess() ? .granted : .unknown
        case .automationTerminal:
            switch Self.terminalStatus(ask: false) {
            case noErr: return .granted
            case -1743: return .denied
            case -1744: return .notDetermined
            default: return .unknown
            }
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .granted
            case .notDetermined: return .notDetermined
            case .denied, .restricted: return .denied
            @unknown default: return .unknown
            }
        case .speech:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: return .granted
            case .notDetermined: return .notDetermined
            case .denied, .restricted: return .denied
            @unknown default: return .unknown
            }
        case .location:
            return await MainActor.run {
                switch Self.locationManager.authorizationStatus {
                case .authorizedAlways, .authorizedWhenInUse: return .granted
                case .notDetermined: return .notDetermined
                case .denied, .restricted: return .denied
                @unknown default: return .unknown
                }
            }
        case .notifications:
            guard Bundle.main.bundleIdentifier != nil else { return .unknown }
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: return .granted
            case .notDetermined: return .notDetermined
            case .denied: return .denied
            @unknown default: return .unknown
            }
        }
    }

    func request(_ kind: PermissionKind) async -> Bool {
        switch kind {
        case .calendars:
            return await (try? EKEventStore().requestFullAccessToEvents()) != nil
        case .reminders:
            return await (try? EKEventStore().requestFullAccessToReminders()) != nil
        case .automationTerminal:
            let result = Self.terminalStatus(ask: true)
            return result == noErr || result == -1743
        case .microphone:
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            return true
        case .speech:
            await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { _ in continuation.resume() }
            }
            return true
        case .notifications:
            guard Bundle.main.bundleIdentifier != nil else { return false }
            return await (try? UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) != nil
        case .location:
            await MainActor.run { Self.locationManager.requestWhenInUseAuthorization() }
            return true
        case .accessibility:
            // Shows the system prompt and adds Ledge to the list. The grant is made in System Settings, so this
            // returns false and the caller opens the pane.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            return false
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
            return false
        }
    }

    private static func eventState(_ type: EKEntityType) -> PermissionState {
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: return .granted
        case .notDetermined: return .notDetermined
        case .writeOnly, .denied, .restricted: return .denied
        @unknown default: return .unknown
        }
    }

    private static func terminalStatus(ask: Bool) -> OSStatus {
        let terminal = NSAppleEventDescriptor(bundleIdentifier: "com.apple.Terminal")
        guard let target = terminal.aeDesc else { return -600 }
        return AEDeterminePermissionToAutomateTarget(target, typeWildCard, typeWildCard, ask)
    }
}

import AppKit
import LedgeCore

/// Opens the AirDrop window with one file ready to send, so all that is left is to pick the iPad.
@MainActor
public enum AirDrop {
    /// Kept while its window is open; AppKit does not keep it.
    private static var service: NSSharingService?

    public static func send(_ file: URL) throws {
        guard let airDrop = NSSharingService(named: .sendViaAirDrop), airDrop.canPerform(withItems: [file]) else {
            throw LedgeError(code: .unavailable, message: "AirDrop isn't available. Turn on Wi-Fi and Bluetooth, then try again.")
        }
        service = airDrop
        NSApp.activate(ignoringOtherApps: true)   // the window would otherwise open behind other apps
        airDrop.perform(withItems: [file])
    }
}

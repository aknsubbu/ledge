import Foundation
import LedgeProto

/// Decisions the menu bar app makes about its settings window and iPad access.
enum HostPolicy {
    /// The window opens by itself only when no device is paired. Nil while that isn't known yet: the slice is loading,
    /// or unavailable (no network at login), which hides the list of a user who has paired.
    static func opensWindowAtLaunch(status: SliceStatus, lan: LanSlice?) -> Bool? {
        guard status != .loading, status != .unavailable else { return nil }
        return lan?.devices?.isEmpty ?? true
    }

    static func modeForPairing(_ mode: UIMode) -> UIMode { mode == .window ? .network : mode }

    static func turningOffNeedsConfirmation(_ lan: LanSlice?) -> Bool { lan?.devices?.isEmpty == false }

    static func windowURL(port: Int, token: String) -> URL? {
        // The UI exchanges the fragment token for a cookie, then strips the fragment and keeps the query.
        URL(string: "http://127.0.0.1:\(port)/?view=host#token=\(token)")
    }
}

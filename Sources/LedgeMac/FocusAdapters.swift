import Foundation
import LedgeCore

/// Reads the configured Focus shortcut names from settings (`settings.focus.onShortcut` / `offShortcut`).
public protocol FocusSettingsReading: Sendable {
    func shortcuts() async -> (on: String?, off: String?)
}

/// Optional reader for current Focus state. Default returns `nil` (Focus state DB requires Full Disk Access).
public protocol FocusStateReading: Sendable {
    func current() async -> Bool?
}

public struct NullFocusStateReader: FocusStateReading {
    public init() {}
    public func current() async -> Bool? { nil }
}

final class HubFocusSettingsReader: FocusSettingsReading, @unchecked Sendable {
    private let lock = NSLock()
    private weak var hub: Hub?

    func attach(_ hub: Hub) {
        lock.withLock { self.hub = hub }
    }

    func shortcuts() async -> (on: String?, off: String?) {
        let hub = lock.withLock { self.hub }
        guard let focus = await hub?.settings().focus else { return (nil, nil) }
        return (focus.onShortcut, focus.offShortcut)
    }
}

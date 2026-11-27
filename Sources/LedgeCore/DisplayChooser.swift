import Foundation
import CoreGraphics

/// Plain-data view of an `NSScreen` so display targeting is testable without AppKit.
public struct ScreenInfo: Sendable, Equatable {
    public var id: Int
    public var name: String
    public var frame: CGRect
    public var visibleFrame: CGRect
    public var isMain: Bool
    public init(id: Int, name: String, frame: CGRect, visibleFrame: CGRect, isMain: Bool) {
        self.id = id
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.isMain = isMain
    }
}

public enum DisplayChooser {
    /// A named target picks that screen. A missing or unknown target picks the largest screen by area
    /// (the main screen wins a tie). Callers pass only screens that do not host Ledge's own window.
    public static func pick(target: String?, screens: [ScreenInfo]) -> ScreenInfo? {
        if let target, let named = screens.first(where: { $0.name == target }) { return named }
        return screens.max { a, b in
            let aa = a.frame.width * a.frame.height, bb = b.frame.width * b.frame.height
            return aa == bb ? (!a.isMain && b.isMain) : aa < bb
        }
    }
}

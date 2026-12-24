import CoreGraphics
import Foundation
import LedgeCore

/// Pure coordinate conversions (Cocoa bottom-left y-up <-> AX/CG top-left y-down) and target-display selection.
public enum WindowsSnapGeometry {
    /// Converts a screen's Cocoa `frame` into AX/CG global coordinates using `primaryHeight = screens[0].frame.height`.
    public static func axFrame(of s: ScreenInfo, primaryHeight: CGFloat) -> CGRect {
        axRectFromCocoa(s.frame, primaryHeight: primaryHeight)
    }

    /// Converts a screen's Cocoa `visibleFrame` (excludes menu bar and Dock) into AX/CG global coordinates.
    public static func axVisibleFrame(of s: ScreenInfo, primaryHeight: CGFloat) -> CGRect {
        axRectFromCocoa(s.visibleFrame, primaryHeight: primaryHeight)
    }

    /// Converts normalized fractions `(0...1)` relative to `screen`'s visible frame into rounded AX/CG coordinates.
    public static func axRect(fractions f: CGRect, screen s: ScreenInfo, primaryHeight: CGFloat) -> CGRect {
        let vis = axVisibleFrame(of: s, primaryHeight: primaryHeight)
        return CGRect(
            x: (vis.minX + f.minX * vis.width).rounded(),
            y: (vis.minY + f.minY * vis.height).rounded(),
            width: (f.width * vis.width).rounded(),
            height: (f.height * vis.height).rounded()
        )
    }

    /// Picks the target display: the `named` one if connected, else the largest (`DisplayChooser`).
    public static func targetScreen(named: String?, screens: [ScreenInfo]) -> ScreenInfo? {
        DisplayChooser.pick(target: named, screens: screens)
    }

    private static func axRectFromCocoa(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(
            x: r.minX,
            y: primaryHeight - r.maxY,
            width: r.width,
            height: r.height
        )
    }
}

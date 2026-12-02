import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import LedgeCore

// MARK: - Domain types & adapter protocols

/// Raw OS window metadata produced by `WindowListing` (distinct from `LedgeProto.WindowInfo`, the slice DTO).
public struct NativeWindowInfo: Sendable, Equatable {
    public var id: Int
    public var pid: Int32
    public var app: String
    public var bundleId: String?
    public var frame: CGRect
    public var layer: Int
    public var onScreen: Bool
    public var frontmost: Bool

    public init(
        id: Int,
        pid: Int32,
        app: String,
        bundleId: String? = nil,
        frame: CGRect,
        layer: Int = 0,
        onScreen: Bool = true,
        frontmost: Bool = false
    ) {
        self.id = id
        self.pid = pid
        self.app = app
        self.bundleId = bundleId
        self.frame = frame
        self.layer = layer
        self.onScreen = onScreen
        self.frontmost = frontmost
    }
}

public protocol WindowListing: Sendable {
    func windows() -> [NativeWindowInfo]
}

public protocol ScreenProviding: Sendable {
    func screens() -> [ScreenInfo]
    var primaryHeight: CGFloat { get }
}

public protocol WindowAccessing: Sendable {
    var isTrusted: Bool { get }
    func title(of w: NativeWindowInfo) -> String?
    func isFullscreen(_ w: NativeWindowInfo) -> Bool?
    func setFrame(_ r: CGRect, of w: NativeWindowInfo) throws
}

public protocol WindowsSettingsReading: Sendable {
    func windowsTarget() async -> String?
}

// MARK: - Real OS adapters

/// Lists on-screen windows via `CGWindowListCopyWindowInfo`. Never reads `kCGWindowName` (that requires Screen Recording).
public struct CGWindowListing: WindowListing {
    public init() {}

    public func windows() -> [NativeWindowInfo] {
        guard let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let frontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var markedFrontmost = false
        var bundleCache: [Int32: String?] = [:]
        var result: [NativeWindowInfo] = []
        result.reserveCapacity(list.count)

        for entry in list {
            guard let id = entry[kCGWindowNumber as String] as? Int,
                  let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            let app = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            let layer = (entry[kCGWindowLayer as String] as? Int) ?? 0
            let onScreen = (entry[kCGWindowIsOnscreen as String] as? Bool) ?? true

            let bundleId: String?
            if let cached = bundleCache[pid] {
                bundleId = cached
            } else {
                let resolved = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
                bundleCache[pid] = resolved
                bundleId = resolved
            }

            var isFrontmost = false
            if !markedFrontmost, let frontPid, pid == frontPid, layer == 0, onScreen {
                isFrontmost = true
                markedFrontmost = true
            }

            result.append(NativeWindowInfo(
                id: id,
                pid: pid,
                app: app,
                bundleId: bundleId,
                frame: frame,
                layer: layer,
                onScreen: onScreen,
                frontmost: isFrontmost
            ))
        }
        return result
    }
}

/// Reads `NSScreen.screens` on the main thread and exposes them as `LedgeCore.ScreenInfo`.
public struct NSScreenProvider: ScreenProviding {
    public init() {}

    public func screens() -> [ScreenInfo] {
        onMain {
            let all = NSScreen.screens
            let primary = all.first
            return all.map { screen in
                let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                return ScreenInfo(
                    id: num?.intValue ?? 0,
                    name: screen.localizedName,
                    frame: screen.frame,
                    visibleFrame: screen.visibleFrame,
                    isMain: screen == primary
                )
            }
        }
    }

    public var primaryHeight: CGFloat {
        onMain { NSScreen.screens.first?.frame.height ?? 0 }
    }

    private func onMain<T>(_ body: () -> T) -> T {
        if Thread.isMainThread { return body() }
        return DispatchQueue.main.sync(execute: body)
    }
}

/// Accessibility (`AXUIElement`) adapter for window titles, fullscreen state, and frame snapping.
public struct AXWindowAccessor: WindowAccessing {
    private typealias AXGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let getWindowFn: AXGetWindowFn? = {
        // RTLD_DEFAULT (-2) searches already-loaded ApplicationServices/HIServices frameworks.
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(sym, to: AXGetWindowFn.self)
    }()

    public init() {}

    /// Non-prompting status query only; prompting is handled by `PermissionsService`.
    public var isTrusted: Bool { AXIsProcessTrusted() }

    public func title(of w: NativeWindowInfo) -> String? {
        guard isTrusted, let el = axElement(for: w) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    public func isFullscreen(_ w: NativeWindowInfo) -> Bool? {
        guard isTrusted, let el = axElement(for: w) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, "AXFullScreen" as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.boolValue ?? (value as? Bool)
    }

    public func setFrame(_ r: CGRect, of w: NativeWindowInfo) throws {
        guard isTrusted else {
            throw LedgeError(code: .denied, message: WindowsService.deniedMessage)
        }
        guard let el = axElement(for: w) else {
            throw LedgeError(code: .notFound, message: "Window not found")
        }
        var pos = r.origin
        var size = r.size
        guard let posVal = AXValueCreate(.cgPoint, &pos),
              let sizeVal = AXValueCreate(.cgSize, &size) else {
            throw LedgeError(code: .internal, message: "Could not encode window frame")
        }
        // Position -> Size -> Position avoids macOS clamping when moving across displays of different sizes.
        let e1 = AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, posVal)
        let e2 = AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, sizeVal)
        let e3 = AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, posVal)
        for err in [e1, e2, e3] {
            switch err {
            case .success: continue
            case .apiDisabled:
                throw LedgeError(code: .denied, message: WindowsService.deniedMessage)
            case .invalidUIElement:
                throw LedgeError(code: .notFound, message: "Window not found")
            default:
                throw LedgeError(code: .internal, message: "Could not move or resize window")
            }
        }
    }

    private func axElement(for w: NativeWindowInfo) -> AXUIElement? {
        let appEl = AXUIElementCreateApplication(w.pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &value) == .success,
              let elements = value as? [AXUIElement] else {
            return nil
        }
        if let getWindow = Self.getWindowFn {
            for el in elements {
                var wid: CGWindowID = 0
                if getWindow(el, &wid) == .success, Int(wid) == w.id {
                    return el
                }
            }
        }
        // Fallback: match by AX position + size equality within 2 pt tolerance.
        for el in elements {
            if let pos = cgPointAttribute(el, kAXPositionAttribute as CFString),
               let size = cgSizeAttribute(el, kAXSizeAttribute as CFString),
               abs(pos.x - w.frame.minX) < 2,
               abs(pos.y - w.frame.minY) < 2,
               abs(size.width - w.frame.width) < 2,
               abs(size.height - w.frame.height) < 2 {
                return el
            }
        }
        return nil
    }

    private func cgPointAttribute(_ el: AXUIElement, _ attr: CFString) -> CGPoint? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &ref) == .success,
              let ref,
              CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero
        return AXValueGetValue(ref as! AXValue, .cgPoint, &pt) ? pt : nil
    }

    private func cgSizeAttribute(_ el: AXUIElement, _ attr: CFString) -> CGSize? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr, &ref) == .success,
              let ref,
              CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var sz = CGSize.zero
        return AXValueGetValue(ref as! AXValue, .cgSize, &sz) ? sz : nil
    }
}

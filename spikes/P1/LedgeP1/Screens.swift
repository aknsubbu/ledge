import AppKit
import CoreGraphics

/// Display helpers. Keyed by CGDirectDisplayID so nothing holds a dangling NSScreen across a disconnect.
enum Screens {
    static func displayID(_ s: NSScreen) -> CGDirectDisplayID {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// True if a width x height pair matches 2518x1836 in either orientation (within 1 unit).
    static func is2518x1836(_ w: Double, _ h: Double) -> Bool {
        let a = min(w, h), b = max(w, h)
        return abs(a - 1836) <= 1 && abs(b - 2518) <= 1
    }

    static func info(_ s: NSScreen, index: Int) -> [String: Any] {
        let id = displayID(s)
        let scale = s.backingScaleFactor
        let pw = Double(CGDisplayPixelsWide(id)), ph = Double(CGDisplayPixelsHigh(id))
        let f = s.frame
        let match = is2518x1836(f.width, f.height) || is2518x1836(f.width * scale, f.height * scale)
            || is2518x1836(pw, ph)
        return [
            "index": index,
            "name": s.localizedName,
            "displayID": id,
            "frame": f,
            "visibleFrame": s.visibleFrame,
            "backingScaleFactor": scale,
            "framePixels": ["w": f.width * scale, "h": f.height * scale],
            "cgPixels": ["w": pw, "h": ph],
            "is2518x1836": match,
            "isPrimary": CGDisplayIsMain(id) != 0,
            "isBuiltin": CGDisplayIsBuiltin(id) != 0,
            "isMirrored": CGDisplayIsInMirrorSet(id) != 0,
            "vendor": CGDisplayVendorNumber(id),
            "model": CGDisplayModelNumber(id),
            "maxFPS": s.maximumFramesPerSecond,
        ]
    }

    static func brief(_ s: NSScreen) -> [String: Any] {
        let all = NSScreen.screens
        return ["name": s.localizedName, "displayID": displayID(s),
                "index": all.firstIndex(of: s) ?? -1, "frame": s.frame, "scale": s.backingScaleFactor]
    }

    static func all() -> [[String: Any]] {
        NSScreen.screens.enumerated().map { info($1, index: $0) }
    }

    /// Resolve a CLI/menu target: index, "main"/"primary", "sidecar"/"2518x1836", else case-insensitive name substring.
    static func resolve(_ spec: String) -> NSScreen? {
        let screens = NSScreen.screens
        let s = spec.trimmingCharacters(in: .whitespaces).lowercased()
        if s.isEmpty { return nil }
        if let i = Int(s) { return screens.indices.contains(i) ? screens[i] : nil }
        if s == "main" || s == "primary" { return screens.first { CGDisplayIsMain(displayID($0)) != 0 } ?? screens.first }
        if s == "sidecar" || s == "2518x1836" { return screens.first { (info($0, index: 0)["is2518x1836"] as? Bool) == true } }
        return screens.first { $0.localizedName.lowercased().contains(s) }
    }
}

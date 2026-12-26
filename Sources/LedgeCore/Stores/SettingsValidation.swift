import Foundation
import LedgeProto

/// Semantic checks beyond decoding. Each returns the first failing path as a message, or nil when valid.
enum SettingsValidation {
    /// Every action name of index 3.3 (`contracts/schema/actions.json`); `lan.blockedActions` must name one of these.
    static let knownActions: Set<String> = [
        "app.launch", "audio.setInputMuted", "audio.setMuted", "audio.setOutput", "audio.setVolume",
        "calendar.join", "canvas.save", "capture.ocr", "capture.screen", "claude.decide", "claude.focusTerminal",
        "claude.inject", "claude.injectImage", "claude.install.apply", "claude.install.preview",
        "claude.install.uninstall", "claude.interrupt", "claude.newSession", "clipboard.copy", "clipboard.copyImage",
        "dictate.start",
        "dictate.stop", "display.setBrightness", "display.sleep", "focus.set", "lan.device.rename",
        "lan.https.disable", "lan.https.enable", "lan.https.share",
        "lan.device.revoke", "lan.pairing.cancel", "lan.pairing.start", "layout.set", "media.command", "mode.apply",
        "modes.setActive", "note.set", "permissions.openSettings", "permissions.request", "power.keepAwake",
        "power.lock", "power.sleep", "proc.terminate", "reminders.toggle", "repo.open", "repo.push", "server.logs",
        "server.open", "server.restart", "server.stop", "settings.set", "timer.pause", "timer.reset", "timer.start",
        "windows.snap",
    ]

    static func check(_ s: SettingsSlice, currentVersion: Int) -> String? {
        if s.version != currentVersion { return "version: must be \(currentVersion)" }
        if !(10...120).contains(s.approvalTimeoutSec) { return "approvalTimeoutSec: must be 10...120" }
        if let c = s.city {
            if !(-90...90).contains(c.lat) { return "city.lat: must be -90...90" }
            if !(-180...180).contains(c.lon) { return "city.lon: must be -180...180" }
        }
        for (i, p) in s.pinnedServers.enumerated() {
            if p.key.isEmpty { return "pinnedServers[\(i)].key: must not be empty" }
            if p.label.isEmpty { return "pinnedServers[\(i)].label: must not be empty" }
            if !(1...65535).contains(p.port) { return "pinnedServers[\(i)].port: must be 1...65535" }
        }
        let keys = s.pinnedServers.map(\.key)
        if Set(keys).count != keys.count { return "pinnedServers: keys must be unique" }
        if s.dock.count > 8 { return "dock: at most 8 entries" }
        for (i, t) in s.promptTemplates.enumerated() where t.text.contains(where: \.isNewline) {
            return "promptTemplates[\(i)].text: must be a single line"
        }
        if let c = s.countdown, c.date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil {
            return "countdown.date: must be YYYY-MM-DD"
        }
        if !(1024...65535).contains(s.lan.port) { return "lan.port: must be 1024...65535" }
        if let unknown = s.lan.blockedActions.first(where: { !knownActions.contains($0) }) {
            return "lan.blockedActions: unknown action \(unknown)"
        }
        return nil
    }

    static let timerMaxSec = 86_400

    /// A timer value (request or timer.json) is usable only when every field is inside its range and the
    /// state has exactly the fields it needs. Anything else is refused before it reaches arithmetic.
    static func timerIsUsable(_ t: TimerSlice) -> Bool {
        guard (1...timerMaxSec).contains(t.durationSec) else { return false }
        if let endsAt = t.endsAt, !(0...(Int.max / 2)).contains(endsAt) { return false }
        if let paused = t.pausedRemainingSec, !(0...timerMaxSec).contains(paused) { return false }
        switch t.state {
        case .running: return t.endsAt != nil && t.pausedRemainingSec == nil
        case .paused: return t.pausedRemainingSec != nil && t.endsAt == nil
        case .idle, .done: return t.endsAt == nil && t.pausedRemainingSec == nil
        }
    }

    /// 6 x 4 grid, `[x, y, w, h]` per widget key, no overlaps.
    static func checkLayout(_ l: LayoutSlice) -> String? {
        if l.version != 1 { return "version: must be 1" }
        var owner: [String: String] = [:]
        for key in l.placed.keys.sorted() {
            if key.isEmpty { return "placed: widget key must not be empty" }
            guard let r = l.placed[key], r.count == 4 else { return "placed.\(key): must be [x,y,w,h]" }
            let (x, y, w, h) = (r[0], r[1], r[2], r[3])
            // Per-field bounds first, so no sum below can overflow (x + w with Int.max would trap).
            if !(0..<6).contains(x) || !(0..<4).contains(y) { return "placed.\(key): outside the 6 x 4 grid" }
            if !(1...6).contains(w) || !(1...4).contains(h) { return "placed.\(key): w and h must be 1...6 and 1...4" }
            if w > 6 - x || h > 4 - y { return "placed.\(key): outside the 6 x 4 grid" }
            for cx in x..<(x + w) {
                for cy in y..<(y + h) {
                    if let other = owner["\(cx),\(cy)"] { return "placed.\(key): overlaps \(other)" }
                    owner["\(cx),\(cy)"] = key
                }
            }
        }
        return nil
    }
}

import Foundation
import LedgeProto

public enum MediaMerge {
    private static let seekThresholdSeconds: Double = 2.0

    /// Adapter result wins if it carries a non-empty title; otherwise AppleScript; otherwise nil.
    public static func merge(adapter: NowPlaying?, script: NowPlaying?) -> NowPlaying? {
        if let adapter, hasTitle(adapter) {
            return adapter
        }
        if let script, hasTitle(script) {
            return script
        }
        return nil
    }

    /// Projects `elapsed` forward from `measuredAt` to `now` while playing; unchanged when paused/stopped.
    public static func normalizedElapsed(for item: NowPlaying, at now: Date) -> Double? {
        guard let elapsed = item.elapsed else { return nil }
        let raw: Double
        if item.state == .playing {
            raw = elapsed + max(0, now.timeIntervalSince(item.measuredAt))
        } else {
            raw = elapsed
        }
        let nonNegative = max(0, raw)
        if let duration = item.duration, duration > 0 {
            return min(duration, nonNegative)
        }
        return nonNegative
    }

    /// True when metadata changed, artwork changed, or position jumped more than 2 s from prediction.
    public static func shouldPublish(previous: NowPlaying?, next: NowPlaying?, now: Date) -> Bool {
        if (previous == nil) != (next == nil) { return true }
        guard let prev = previous, let curr = next else { return false }

        if prev.app != curr.app
            || prev.state != curr.state
            || prev.title != curr.title
            || prev.artist != curr.artist
            || prev.album != curr.album
            || prev.shuffle != curr.shuffle
            || prev.repeatMode != curr.repeatMode
            || prev.duration != curr.duration
            || prev.can != curr.can
            || prev.artwork != curr.artwork
            || prev.artworkMime != curr.artworkMime {
            return true
        }

        let predicted = normalizedElapsed(for: prev, at: now)
        let actual = normalizedElapsed(for: curr, at: now)
        switch (predicted, actual) {
        case (nil, nil):
            return false
        case (let p?, let a?):
            return abs(a - p) > seekThresholdSeconds
        default:
            return true
        }
    }

    private static func hasTitle(_ item: NowPlaying) -> Bool {
        guard item.state != .stopped, let title = item.title else { return false }
        return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

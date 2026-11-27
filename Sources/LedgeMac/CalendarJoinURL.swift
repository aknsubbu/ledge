import Foundation

/// Finds a video-call join link in an event's url, location or notes (source order, first source with a match wins).
public enum JoinURLExtractor {
    private static let tail = #"[^\s<>"']+"#

    /// Host is anchored by `//` or `.`; all patterns are case-insensitive and require `https://`.
    private static let patterns: [String] = [
        // zoom
        #"https://(?:[\w-]+\.)*zoom\.us/"# + tail,
        // google meet
        #"https://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}(?:\?[^\s<>"']*)?"#,
        // teams
        #"https://teams\.microsoft\.com/l/meetup-join/"# + tail,
        #"https://teams\.live\.com/meet/"# + tail,
        // webex
        #"https://(?:[\w-]+\.)*webex\.com/(?:(?:meet|join)/[^\s<>"']+|[^\s/]+/j\.php\?[^\s<>"']+)"#,
    ]

    private static let finders: [NSRegularExpression] = patterns.map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    private static let validators: [NSRegularExpression] = patterns.map { try! NSRegularExpression(pattern: "^(?:\($0))$", options: [.caseInsensitive]) }
    private static let trailing = CharacterSet(charactersIn: ".,;)>\"'")

    public static func extract(url: URL?, location: String?, notes: String?) -> URL? {
        for source in [url?.absoluteString, location, notes] {
            if let source, let found = firstMatch(in: source) { return found }
        }
        return nil
    }

    /// Earliest match across all patterns, after stripping trailing punctuation; a stripped candidate must still match its pattern in full.
    private static func firstMatch(in text: String) -> URL? {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var best: (location: Int, text: String)?
        for (i, finder) in finders.enumerated() {
            for m in finder.matches(in: text, range: full) {
                let candidate = strip(ns.substring(with: m.range))
                let range = NSRange(location: 0, length: (candidate as NSString).length)
                guard validators[i].firstMatch(in: candidate, range: range) != nil else { continue }
                if best == nil || m.range.location < best!.location { best = (m.range.location, candidate) }
                break
            }
        }
        return best.flatMap { URL(string: $0.text) }
    }

    private static func strip(_ s: String) -> String {
        var scalars = Substring(s).unicodeScalars
        while let last = scalars.last, trailing.contains(last) { scalars.removeLast() }
        return String(scalars)
    }
}

public enum CalendarEventID {
    /// Recurring instances share `eventIdentifier`, so the slice id adds the instance start (unix seconds).
    public static func make(identifier: String, start: Date) -> String {
        "\(identifier)#\(Int(start.timeIntervalSince1970))"
    }
}

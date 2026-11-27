import Foundation
import Testing
@testable import LedgeMac

@Suite struct CalendarJoinURLTests {
    private func extract(url: String? = nil, location: String? = nil, notes: String? = nil) -> String? {
        JoinURLExtractor.extract(url: url.flatMap(URL.init(string:)), location: location, notes: notes)?.absoluteString
    }

    private static let positives: [String] = [
        // zoom
        "https://zoom.us/j/123456789?pwd=abc",
        "https://us02web.zoom.us/j/987654321",
        "https://acme.zoom.us/my/jane",
        // meet
        "https://meet.google.com/abc-defg-hij",
        "https://meet.google.com/abc-defg-hij?authuser=1",
        // teams
        "https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%7d",
        "https://teams.live.com/meet/9876543210?p=abc",
        // webex
        "https://acme.webex.com/meet/jane",
        "https://acme.webex.com/acme/j.php?MTID=m123",
    ]

    private static let negatives: [String] = [
        // zoom
        "https://zoom.us/", "https://notzoom.us/j/1", "https://zoom.us.evil.com/j/1", "http://zoom.us/j/1", "zoom.us/j/1",
        // meet
        "https://meet.google.com/landing", "https://meet.google.com/abc-defg",
        // teams
        "https://teams.microsoft.com/l/channel/1",
        // webex
        "https://www.webex.com/pricing.html",
    ]

    @Test func testExtractionTable() {
        for p in Self.positives {
            #expect(extract(url: p) == p, "positive (url): \(p)")
            #expect(extract(location: p) == p, "positive (location): \(p)")
            #expect(extract(notes: "Join here: \(p) see you") == p, "positive (notes): \(p)")
        }
        for n in Self.negatives {
            #expect(extract(url: n) == nil, "negative (url): \(n)")
            #expect(extract(location: n) == nil, "negative (location): \(n)")
            #expect(extract(notes: "Join here: \(n) see you") == nil, "negative (notes): \(n)")
        }
    }

    @Test func testPatternsAreCaseInsensitive() {
        #expect(extract(notes: "HTTPS://ZOOM.US/J/1") == "HTTPS://ZOOM.US/J/1")
        #expect(extract(notes: "https://Meet.Google.com/ABC-DEFG-HIJ") == "https://Meet.Google.com/ABC-DEFG-HIJ")
    }

    @Test func testSourcePrecedenceUrlThenLocationThenNotes() {
        #expect(extract(url: "https://zoom.us/j/1", notes: "https://meet.google.com/abc-defg-hij") == "https://zoom.us/j/1")
        #expect(extract(url: "https://example.com/x", location: "https://meet.google.com/abc-defg-hij",
                        notes: "https://zoom.us/j/1") == "https://meet.google.com/abc-defg-hij")
        #expect(extract(notes: "https://meet.google.com/abc-defg-hij") == "https://meet.google.com/abc-defg-hij")
        #expect(extract(url: "https://example.com/x", location: "Room 4", notes: "no link") == nil)
        #expect(extract() == nil)
    }

    @Test func testEarliestMatchWinsWithinOneSource() {
        let notes = "first https://meet.google.com/abc-defg-hij then https://zoom.us/j/1"
        #expect(extract(notes: notes) == "https://meet.google.com/abc-defg-hij")
    }

    @Test func testHtmlHrefInNotesExtractsWithoutQuote() {
        #expect(extract(notes: #"<a href="https://zoom.us/j/1">Join</a>"#) == "https://zoom.us/j/1")
        #expect(extract(notes: "<https://zoom.us/j/1>") == "https://zoom.us/j/1")
    }

    @Test func testTrailingPunctuationStripped() {
        #expect(extract(notes: "(join at https://zoom.us/j/1).") == "https://zoom.us/j/1")
        #expect(extract(notes: "https://zoom.us/j/1,") == "https://zoom.us/j/1")
        #expect(extract(notes: "https://zoom.us/j/1;") == "https://zoom.us/j/1")
    }

    @Test func testStrippingCannotLeaveAnInvalidMatch() {
        // "https://zoom.us/." would strip to the path-less "https://zoom.us/", which is not a join link.
        #expect(extract(notes: "https://zoom.us/.") == nil)
    }
}

import Foundation
import Testing
import LedgeProto
@testable import LedgeClaude

/// Reads a contract statusline fixture (read-only) relative to this file.
func statuslineFixture(_ name: String, file: StaticString = #filePath) throws -> JSONValue {
    let url = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("contracts/fixtures/statusline/\(name).json")
    return try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
}

func statuslineIngest(_ payload: JSONValue, asOf: Int = 100, pid: Int? = 4242, tty: String? = "/dev/ttys002") -> StatuslineIngest {
    StatuslineIngest(payload: payload, claudePid: pid, tty: tty, ts: asOf * 1_000_000_000)
}

@Suite struct StatuslineStoreTests {
    @Test func testParseFull() throws {
        let s = StatuslineParser.parse(statuslineIngest(try statuslineFixture("full")))
        #expect(s.sessionId == "00000000-0000-4000-8000-000000000000")
        #expect(s.cwd == "/Users/me/Dev/ledge/spikes/sandbox/s3")
        #expect(s.contextPct == 7)
        #expect(s.tokensIn == 68337)
        #expect(s.tokensOut == 4)
        #expect(s.costUsd == 0.3007522)
        #expect(s.linesAdded == 0 && s.linesRemoved == 0)
        #expect(s.model == "Sonnet 5.5")
        #expect(s.fiveHour == UsageWindow(usedPct: 14, resetsAt: 1795761000))
        #expect(s.sevenDay == UsageWindow(usedPct: 11, resetsAt: 1796295600))
        #expect(s.spendLimit == nil)
    }

    @Test func testParseNullContext() throws {
        let s = StatuslineParser.parse(statuslineIngest(try statuslineFixture("null-context")))
        #expect(s.contextPct == nil)
        #expect(s.model == "Sonnet 5.5")
        #expect(s.costUsd != nil)
        #expect(s.tokensIn != nil)
    }

    @Test func testParseNoRateLimits() throws {
        for name in ["no-rate-limits", "first-render"] {
            let s = StatuslineParser.parse(statuslineIngest(try statuslineFixture(name)))
            #expect(s.fiveHour == nil && s.sevenDay == nil && s.spendLimit == nil)
        }
    }

    @Test func testSevenDayOnlyFixtureLeavesFiveHourAbsent() throws {
        let s = StatuslineParser.parse(statuslineIngest(try statuslineFixture("seven-day-only")))
        #expect(s.fiveHour == nil)
        #expect(s.sevenDay == UsageWindow(usedPct: 11, resetsAt: 1796295600))
    }

    @Test func testSpendLimitParsedButNotMappedToWindows() throws {
        let s = StatuslineParser.parse(statuslineIngest(try statuslineFixture("spend-limit")))
        #expect(s.spendLimit == UsageWindow(usedPct: 80, resetsAt: 1796990400))
        #expect(s.fiveHour?.usedPct == 14)
        #expect(s.sevenDay?.usedPct == 11)
    }

    @Test func testUsedPctClampedAndInvalidWindowIgnored() {
        func window(_ pct: JSONValue, resetsAt: JSONValue = .int(2_000_000_000)) -> UsageWindow? {
            let payload = JSONValue.object(["session_id": .string("s"), "rate_limits": .object([
                "five_hour": .object(["used_percentage": pct, "resets_at": resetsAt])])])
            return StatuslineParser.parse(statuslineIngest(payload)).fiveHour
        }
        #expect(window(.int(-5)) == nil)
        #expect(window(.double(.nan)) == nil)
        #expect(window(.int(101)) == nil)
        #expect(window(.null) == nil)
        #expect(window(.string("40")) == nil)
        #expect(window(.int(40), resetsAt: .null) == nil)
        #expect(window(.int(0))?.usedPct == 0)
        #expect(window(.double(100.00005))?.usedPct == 100)
        #expect(window(.int(40))?.usedPct == 40)
    }

    @Test func testResetsAtDecoderAcceptsIntAndDoubleOnly() {
        #expect(ResetsAtDecoder.decode(.int(1795761000)) == 1795761000)
        #expect(ResetsAtDecoder.decode(.double(1795761000.0)) == 1795761000)
        #expect(ResetsAtDecoder.decode(.string("2026-11-26T06:30:00Z")) == nil)
        #expect(ResetsAtDecoder.decode(.double(.nan)) == nil)
        #expect(ResetsAtDecoder.decode(.null) == nil)
    }
}

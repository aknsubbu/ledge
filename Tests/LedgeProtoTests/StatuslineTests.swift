import Foundation
import Testing
@testable import LedgeProto

struct StatuslineTests {
    static func payload(_ name: String) throws -> StatuslinePayload {
        let url = FixtureLoader.fixtures.appendingPathComponent("statusline/\(name).json")
        return try JSONDecoder().decode(StatuslinePayload.self, from: Data(contentsOf: url))
    }

    @Test func testStatuslineFixturesDecodeWithMissingRateLimits() throws {
        let none = try Self.payload("no-rate-limits")
        #expect(none.rateLimits == nil)
        let nullCtx = try Self.payload("null-context")
        #expect(nullCtx.contextWindow != nil)
        #expect(nullCtx.contextWindow?.usedPercentage == nil)
    }

    @Test func testFullFixtureHasBothWindows() throws {
        let full = try Self.payload("full")
        #expect(full.rateLimits?.fiveHour?.usedPercentage != nil)
        #expect(full.rateLimits?.fiveHour?.resetsAt != nil)
        #expect(full.rateLimits?.sevenDay != nil)
        #expect(full.contextWindow?.usedPercentage != nil)
        #expect(full.cost?.totalCostUsd != nil)
    }

    @Test func testSpendLimitFixture() throws {
        let p = try Self.payload("spend-limit")
        #expect(p.rateLimits?.spendLimit != nil)
    }

    @Test func testIngestExposesTypedPayload() throws {
        let url = FixtureLoader.fixtures.appendingPathComponent("statusline/full.json")
        let raw = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
        let ingest = StatuslineIngest(v: 1, payload: raw, claudePid: nil, tty: nil, ts: 5)
        #expect(try ingest.decodedPayload().sessionId == raw["session_id"]?.stringValue)
    }

    @Test func testRealCapturesShapeVariants() throws {
        let first = try Self.payload("first-render")
        #expect(first.rateLimits == nil)
        #expect(first.contextWindow?.usedPercentage == nil)
        let sevenOnly = try Self.payload("seven-day-only")
        #expect(sevenOnly.rateLimits?.fiveHour == nil)
        #expect(sevenOnly.rateLimits?.sevenDay?.usedPercentage == 11)
        #expect(sevenOnly.rateLimits?.spendLimit == nil)
        let full = try Self.payload("full")
        #expect(full.rateLimits?.fiveHour?.resetsAt == 1795761000)
        #expect(full.contextWindow?.usedPercentage == 7)
    }
}

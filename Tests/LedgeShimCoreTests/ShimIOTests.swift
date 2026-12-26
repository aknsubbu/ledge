import Testing
import Foundation
@testable import LedgeShimCore

/// S5 IO rules, exercised in-process against a fake server. Serialized: these assert elapsed time.
/// The overall deadlines are long and the upper limits generous, so that a busy machine cannot fail a test,
/// while giving up late (at the overall deadline, or never) still does.
@Suite(.serialized) struct ShimIOTests {
    func server(_ mode: FakeMode) throws -> (FakeIngestServer, TempDir) {
        let dir = TempDir()
        let s = FakeIngestServer(socketPath: dir.socketPath, mode: mode)
        try s.start()
        return (s, dir)
    }
    let body = Array(#"{"v":1}"#.utf8)

    @Test func testDoesNotHalfCloseWriteSide() throws {
        let (s, dir) = try server(.reply(status: 200, body: #"{"decision":"allow"}"#, delay: 0.15))
        defer { s.stop(); dir.cleanup() }
        let r = UDSClient.post(socketPath: s.socketPath, urlPath: "/ingest/hook", body: body, overall: .after(3), replyWait: nil)
        #expect(r?.status == 200)
        #expect(r?.body == Array(#"{"decision":"allow"}"#.utf8))
        #expect(s.eofBeforeReply == false)   // shutdown(SHUT_WR) would have shown EOF while the approval was held
    }

    @Test func testReadsReplyBeforeExit() throws {
        let (s, dir) = try server(.reply(status: 204, body: "", delay: 0.010))
        defer { s.stop(); dir.cleanup() }
        let t0 = Deadline.monotonicNow()
        let r = UDSClient.post(socketPath: s.socketPath, urlPath: "/ingest/hook", body: body, overall: .after(3), replyWait: 1)
        let elapsed = Double(Deadline.monotonicNow() - t0) / 1e9
        #expect(r?.status == 204)
        #expect(elapsed >= 0.010)            // it waited for the reply, not just the flush
        #expect(s.eofBeforeReply == false)
        #expect(s.requests.count == 1)
        #expect(s.requests.first?.path == "/ingest/hook")
        #expect(s.requests.first?.body == Data(body))
    }

    @Test func testNonDecisionEventTimesOutAt20ms() throws {
        let (s, dir) = try server(.silent)
        defer { s.stop(); dir.cleanup() }
        let t0 = Deadline.monotonicNow()
        let r = UDSClient.post(socketPath: s.socketPath, urlPath: "/ingest/hook", body: body, overall: .after(3), replyWait: 0.020)
        let elapsed = Double(Deadline.monotonicNow() - t0) / 1e9
        #expect(r == nil)
        #expect(elapsed >= 0.018 && elapsed < promptExit, "elapsed \(elapsed)")
        #expect(s.waitForRequests(1))
        #expect(s.waitForClose())
        let gap = Double(s.closedAt[0] - s.requests[0].receivedAt) / 1e9
        // No lower limit: the server stamps both times, so a late server thread shortens the gap.
        #expect(gap < promptExit, "server saw the close \(gap) s after the request")
    }

    @Test func testSingleDeadlineAcrossPhases() throws {
        // A reply dripping one byte every 10 ms: a per-read timeout would re-arm until it all arrived (over 2 s).
        let (s, dir) = try server(.drip(interval: 0.010))
        defer { s.stop(); dir.cleanup() }
        var t0 = Deadline.monotonicNow()
        let r1 = UDSClient.post(socketPath: s.socketPath, urlPath: "/ingest/hook", body: body, overall: .after(0.150), replyWait: 0.020)
        var elapsed = Double(Deadline.monotonicNow() - t0) / 1e9
        #expect(r1 == nil)
        #expect(elapsed < promptExit, "non-decision elapsed \(elapsed)")
        // decision wait: one deadline for the whole exchange
        t0 = Deadline.monotonicNow()
        let r2 = UDSClient.post(socketPath: s.socketPath, urlPath: "/ingest/hook", body: body, overall: .after(0.25), replyWait: nil)
        elapsed = Double(Deadline.monotonicNow() - t0) / 1e9
        #expect(r2 == nil)
        #expect(elapsed >= 0.24 && elapsed < promptExit, "decision elapsed \(elapsed)")
    }

    @Test func testMissingAndStaleSocketFailFast() throws {
        for mode in [FakeMode.missing, .stale] {
            let (s, dir) = try server(mode)
            defer { s.stop(); dir.cleanup() }
            let t0 = Deadline.monotonicNow()
            let r = UDSClient.post(socketPath: s.socketPath, urlPath: "/ingest/hook", body: body, overall: .after(3), replyWait: nil)
            let elapsed = Double(Deadline.monotonicNow() - t0) / 1e9
            #expect(r == nil)
            #expect(elapsed < promptExit, "elapsed \(elapsed)")
        }
    }

    @Test func testOverlongSocketPathFailsOpen() {
        let long = "/tmp/" + String(repeating: "a", count: 120) + "/ingest.sock"
        #expect(UDSClient.post(socketPath: long, urlPath: "/x", body: body, overall: .after(0.1), replyWait: 0.02) == nil)
    }
}

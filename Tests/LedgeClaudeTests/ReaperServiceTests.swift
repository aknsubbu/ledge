import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeClaude

@Suite struct ReaperServiceTests {
    let clock = ManualClock()
    let inspector = FakeInspector()
    let manager = FakeManager()
    var nowS: Int { Int(clock.now().timeIntervalSince1970) }

    func make() -> ReaperService { ReaperService(manager: manager, inspector: inspector, clock: clock) }
    func rec(_ id: String = "s1", pid: Int? = 100, silentFor: Int = 0, status: SessionStatus = .working,
             pending: Bool = false) -> SessionRecord {
        SessionRecord(id: id, pid: pid, lastEventAt: nowS - silentFor, status: status, hasPendingApproval: pending)
    }

    // RF3
    @Test func testPidReuseAliveButDifferentStartTimeIsReaped() async {
        let svc = make()
        manager.set([rec()]); inspector.set(100, 1000)
        await svc.tick()
        #expect(manager.reaped.isEmpty)
        inspector.set(100, 2000)   // same pid, now a different process
        await svc.tick()
        #expect(manager.reaped.map(\.id) == ["s1"])
        #expect(manager.reaped.first?.reason == "pidReused")
    }

    // RF3
    @Test func testCrashWithoutSessionEndReaped() async {
        let svc = make()
        manager.set([rec()]); inspector.set(100, 1000)
        await svc.tick()
        inspector.set(100, nil)
        await svc.tick()
        #expect(manager.reaped.first?.reason == "processGone")
    }

    @Test func testAliveSameStartTimeKept() async {
        let svc = make()
        manager.set([rec()]); inspector.set(100, 1000)
        for _ in 0..<3 { await svc.tick() }
        #expect(manager.reaped.isEmpty && manager.demoted.isEmpty)
    }

    @Test func testStartTimeRecordedAtFirstSight() async {
        let svc = make()
        manager.set([rec(status: .working)]); inspector.set(100, 100)
        await svc.tick()
        manager.set([rec(status: .needsYou)])   // status change in between
        await svc.tick()
        #expect(manager.reaped.isEmpty)
        inspector.set(100, 101)
        await svc.tick()
        #expect(manager.reaped.first?.reason == "pidReused")
    }

    @Test func testPidChangeReRecords() async {
        let svc = make()
        manager.set([rec(pid: 100)]); inspector.set(100, 1000); inspector.set(200, 5000)
        await svc.tick()
        manager.set([rec(pid: 200)])   // re-reported different pid replaces the entry, no reap
        await svc.tick()
        await svc.tick()
        #expect(manager.reaped.isEmpty)
        inspector.set(200, 5001)
        await svc.tick()
        #expect(manager.reaped.first?.reason == "pidReused")
    }

    @Test func testFirstSightDeadReaped() async {
        let svc = make()
        manager.set([rec()])   // inspector has no entry for pid 100
        await svc.tick()
        #expect(manager.reaped.first?.reason == "processGone")
    }

    @Test func testDemotionBoundary() async {
        let svc = make()
        inspector.set(100, 1000)
        manager.set([rec(silentFor: 3599)]); await svc.tick()
        #expect(manager.demoted.isEmpty)
        manager.set([rec(silentFor: 3600)]); await svc.tick()
        #expect(manager.demoted == ["s1"])
        manager.set([rec(silentFor: 7200, status: .idle)]); await svc.tick()
        #expect(manager.demoted == ["s1"])   // already idle: not demoted again
        manager.set([rec(silentFor: 7200, pending: true)]); await svc.tick()
        #expect(manager.demoted == ["s1"])   // pending approval blocks demotion
        #expect(manager.reaped.isEmpty)
    }

    @Test func testNoPidNeverReapedByLivenessButReapedAtSixHours() async {
        let svc = make()
        manager.set([rec(pid: nil, silentFor: 5 * 3600 + 59 * 60)]); await svc.tick()
        #expect(manager.reaped.isEmpty && inspector.calls == 0)
        manager.set([rec(pid: nil, silentFor: 6 * 3600)]); await svc.tick()
        #expect(manager.reaped.first?.reason == "silent")
    }

    @Test func testLiveButSixHoursSilentIsDemotedNotReaped() async {
        let svc = make()
        inspector.set(100, 1000)
        manager.set([rec(silentFor: 6 * 3600 + 1)]); await svc.tick()
        #expect(manager.reaped.isEmpty)
        #expect(manager.demoted == ["s1"])
    }

    @Test func testTickCadenceTenSeconds() async throws {
        let svc = make()
        manager.set([rec()]); inspector.set(100, 1000)
        await svc.start(hub: Hub(paths: try makeTestPaths()))
        #expect(await waitUntil { clock.sleeperCount == 1 })
        clock.advance(by: .seconds(9))
        try? await Task.sleep(for: .milliseconds(30))
        #expect(inspector.calls == 0)
        clock.advance(by: .seconds(1))
        #expect(await waitUntil { inspector.calls == 1 })
        #expect(await waitUntil { clock.sleeperCount == 1 })
        clock.advance(by: .seconds(10))
        #expect(await waitUntil { inspector.calls == 2 })
        await svc.stop()
    }

    @Test func testStopCancelsLoop() async throws {
        let svc = make()
        manager.set([rec()]); inspector.set(100, 1000)
        await svc.start(hub: Hub(paths: try makeTestPaths()))
        #expect(await waitUntil { clock.sleeperCount == 1 })
        await svc.stop()
        #expect(await waitUntil { clock.sleeperCount == 0 })
        clock.advance(by: .seconds(60))
        try? await Task.sleep(for: .milliseconds(30))
        #expect(inspector.calls == 0)
    }

    @Test func testHandleIsNotMine() async throws {
        #expect(try await make().handle(action: "claude.decide", params: Data()) == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
    func testLiveInspectorReportsOwnProcessStartTime() {
        let insp = LibprocInspector()
        let start = insp.startTime(of: ProcessInfo.processInfo.processIdentifier)
        let now = Int(Date().timeIntervalSince1970)
        #expect(start != nil && start! <= now && start! > now - 86_400)
        #expect(insp.startTime(of: 99_999_999) == nil)
    }

    @Test func aSessionWaitingForAnAnswerIsNeverDemotedByTime() async {
        let svc = make()
        manager.set([rec(silentFor: 7200, status: .needsYou)]); inspector.set(100, 1000)
        await svc.tick()
        #expect(manager.demoted.isEmpty)
    }
}

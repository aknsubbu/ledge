import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeSystem

private let live = ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"

private func makeService(
    _ table: FakeProcessTable, control: FakeProcessControl = FakeProcessControl(), clock: ManualClock = ManualClock()
) async throws -> (ProcessService, Hub, ManualClock) {
    let hub = Hub(paths: try makeTestPaths())
    let svc = ProcessService(table: table, control: control, clock: clock)
    await svc.start(hub: hub, loop: false)
    return (svc, hub, clock)
}

private func expectFailure(_ code: ErrorCode, _ body: () async throws -> Void) async {
    do {
        try await body()
        Issue.record("expected \(code)")
    } catch let e as LedgeError {
        #expect(e.code == code)
    } catch {
        Issue.record("unexpected error \(error)")
    }
}

@Suite struct ProcessServiceTests {
    // MARK: sampling

    @Test func testTop8ByCpuFromTwoSnapshots() async throws {
        let table = FakeProcessTable((1...10).map { rawProc(Int32($0) + 1000, comm: "p\($0)", cpuNs: 0) })
        let (svc, hub, clock) = try await makeService(table)
        await svc.sample()
        clock.advance(by: .seconds(2))
        // Over 2 s of wall time: pid 1001 used 0.2 s (10 %), pid 1010 used 4 s (200 %, two cores busy).
        table.set((1...10).map { i in
            rawProc(Int32(i) + 1000, comm: "p\(i)", cpuNs: UInt64(i == 10 ? 4_000_000_000 : i * 200_000_000))
        })
        await svc.sample()
        let (status, slice) = try await procsSlice(hub)
        #expect(status == .ok)
        let rows = try #require(slice?.rows)
        #expect(rows.count == 8)
        #expect(rows.first?.pid == 1010)
        #expect(abs((rows.first?.cpuPct ?? 0) - 200) < 0.001)
        #expect(rows.map(\.cpuPct) == rows.map(\.cpuPct).sorted(by: >))
        #expect(!rows.contains { $0.pid == 1001 || $0.pid == 1002 })
        #expect(abs(rows[1].cpuPct - 90) < 0.001) // pid 1009: 9 x 0.2 s / 2 s
    }

    @Test func testFirstSampleIsLoading() async throws {
        let (svc, hub, _) = try await makeService(FakeProcessTable([rawProc(1001)]))
        await svc.sample()
        let (status, slice) = try await procsSlice(hub)
        #expect(status == .loading)
        #expect(slice == nil)
    }

    @Test func testNewPidHasNoRowUntilSecondSample() async throws {
        let table = FakeProcessTable([rawProc(1001, cpuNs: 0)])
        let (svc, hub, clock) = try await makeService(table)
        await svc.sample()
        clock.advance(by: .seconds(2))
        table.set([rawProc(1001, cpuNs: 1_000_000_000), rawProc(1002, cpuNs: 9_000_000_000)])
        await svc.sample()
        var rows = try #require(try await procsSlice(hub).slice?.rows)
        #expect(rows.map(\.pid) == [1001])
        clock.advance(by: .seconds(2))
        table.set([rawProc(1001, cpuNs: 1_000_000_000), rawProc(1002, cpuNs: 11_000_000_000)])
        await svc.sample()
        rows = try #require(try await procsSlice(hub).slice?.rows)
        #expect(rows.map(\.pid) == [1002, 1001])
    }

    @Test func testBaselineKeyedByPidAndStartedAt() async throws {
        let table = FakeProcessTable([rawProc(1001, startedAt: 100, cpuNs: 50_000_000_000)])
        let (svc, hub, clock) = try await makeService(table)
        await svc.sample()
        clock.advance(by: .seconds(2))
        // Same pid, new process (startedAt differs): no delta against the old baseline.
        table.set([rawProc(1001, startedAt: 500, cpuNs: 10_000_000)])
        await svc.sample()
        let (status, slice) = try await procsSlice(hub)
        #expect(status == .ok)
        #expect(slice?.rows.isEmpty == true)
    }

    @Test func testListFailureIsUnavailableNotEmpty() async throws {
        let table = FakeProcessTable([rawProc(1001)])
        table.setFailing(true)
        let (svc, hub, _) = try await makeService(table)
        await svc.sample()
        let (status, slice) = try await procsSlice(hub)
        #expect(status == .unavailable)
        #expect(slice == nil)
    }

    @Test func testRowsCarryGroupNameKillableAndCwdOnlyForFinalRows() async throws {
        var first = (1...9).map { rawProc(Int32($0) + 2000, comm: "p\($0)", cpuNs: 0) }
        first.append(rawProc(3000, uid: 0, startedAt: 7, comm: "node", path: "/usr/local/bin/node", cpuNs: 0))
        let table = FakeProcessTable(first, cwds: [3000: "/Users/me/Dev/shop"])
        let (svc, hub, clock) = try await makeService(table)
        await svc.sample()
        clock.advance(by: .seconds(1))
        table.set(first.map { p in
            var q = p
            q.cpuTimeNs = p.pid == 3000 ? 900_000_000 : UInt64(p.pid - 2000) * 1_000_000
            return q
        })
        await svc.sample()
        let rows = try #require(try await procsSlice(hub).slice?.rows)
        let node = try #require(rows.first)
        #expect(node.pid == 3000 && node.startedAt == 7)
        #expect(node.name == "node · shop")
        #expect(node.group == "node")
        #expect(node.killable == false) // uid 0 != own uid
        #expect(rows.dropFirst().allSatisfy { $0.killable })
        #expect(table.requestedCwds.count <= 8)
    }

    @Test func testLoopSamplesEveryTwoSeconds() async throws {
        let table = FakeProcessTable([rawProc(1001, cpuNs: 0)])
        let hub = Hub(paths: try makeTestPaths())
        let clock = ManualClock()
        let svc = ProcessService(table: table, control: FakeProcessControl(), clock: clock)
        await svc.start(hub: hub)
        for _ in 0..<5000 where clock.sleeperCount == 0 { await Task.yield() }
        #expect(clock.sleeperCount == 1)
        table.set([rawProc(1001, cpuNs: 1_000_000_000)])
        clock.advance(by: .seconds(2))
        var ok = false
        for _ in 0..<5000 {
            if try await procsSlice(hub).status == .ok { ok = true; break }
            await Task.yield()
        }
        #expect(ok)
        await svc.stop()
    }

    // MARK: pure rules

    @Test(arguments: [
        ("/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/1/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper", "Google Chrome Helper", "Google Chrome"),
        ("/usr/bin/ssh", "ssh", "ssh"),
        ("/Applications/Safari.app/Contents/Frameworks/WebKit.framework/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent", "com.apple.WebKit.WebContent", "Safari"),
    ])
    func testGroupTable(path: String, comm: String, expected: String) {
        #expect(ProcessRules.group(path: path, comm: comm) == expected)
    }

    @Test func testGroupFallsBackToCommWithoutPath() {
        #expect(ProcessRules.group(path: nil, comm: "weirdd") == "weirdd")
    }

    @Test func testNameAppendsCwdBasenameForInterpreters() {
        #expect(ProcessRules.displayName(path: "/usr/local/bin/node", comm: "node", cwd: "/Users/me/Dev/shop") == "node · shop")
        #expect(ProcessRules.displayName(path: "/bin/zsh", comm: "zsh", cwd: "/Users/me/Dev/shop") == "zsh")
        #expect(ProcessRules.displayName(path: "/opt/homebrew/bin/python3.12", comm: "python3.12", cwd: "/Users/me/api") == "python3.12 · api")
        #expect(ProcessRules.displayName(path: "/usr/local/bin/node", comm: "node", cwd: nil) == "node")
        #expect(ProcessRules.displayName(path: nil, comm: "ruby", cwd: "/x/blog") == "ruby · blog")
    }

    @Test(arguments: [
        (rawProc(1001, uid: 501), true),
        (rawProc(1001, uid: 0), false),
        (rawProc(1001, uid: 502), false),
        (rawProc(1, uid: 501), false),
        (rawProc(0, uid: 501), false),
        (rawProc(4242, uid: 501), false),
        (rawProc(1001, uid: 501, comm: "kernel_task"), false),
        (rawProc(1001, uid: 501, comm: "WindowServer"), false),
        (rawProc(1001, uid: 501, comm: "loginwindow"), false),
        (rawProc(1001, uid: 501, comm: "launchd"), false),
    ])
    func testKillableTable(p: RawProc, expected: Bool) {
        #expect(ProcessRules.isKillable(p, ownUID: 501, ownPID: 4242) == expected)
    }

    // MARK: proc.terminate

    @Test func testTerminateRevalidatesStartedAt() async throws {
        let table = FakeProcessTable([rawProc(1001, startedAt: 200)])
        let control = FakeProcessControl()
        let (svc, _, _) = try await makeService(table, control: control)
        await expectFailure(.invalidState) {
            _ = try await svc.handle(action: "proc.terminate", params: terminateParams(pid: 1001, startedAt: 100, force: false))
        }
        #expect(control.signals.isEmpty)
    }

    @Test func testTerminateRefusesSelf() async throws {
        let table = FakeProcessTable([rawProc(4242, startedAt: 100)])
        let control = FakeProcessControl(ownPID: 4242)
        let (svc, _, _) = try await makeService(table, control: control)
        await expectFailure(.denied) {
            _ = try await svc.handle(action: "proc.terminate", params: terminateParams(pid: 4242, startedAt: 100, force: true))
        }
        #expect(control.signals.isEmpty)
    }

    @Test(arguments: [
        rawProc(1001, uid: 0, comm: "rootd"),
        rawProc(1001, uid: 502, comm: "otheruser"),
        rawProc(1001, uid: 501, comm: "WindowServer"),
        rawProc(1001, uid: 501, comm: "loginwindow"),
        rawProc(1, uid: 501, comm: "launchd"),
    ])
    func testTerminateRefusesOtherUidAndProtectedNames(p: RawProc) async throws {
        let table = FakeProcessTable([p])
        let control = FakeProcessControl()
        let (svc, _, _) = try await makeService(table, control: control)
        await expectFailure(.denied) {
            _ = try await svc.handle(action: "proc.terminate", params: terminateParams(pid: p.pid, startedAt: p.startedAt, force: false))
        }
        #expect(control.signals.isEmpty)
    }

    @Test func testTerminateDeniesForeignOwnerWhenTaskInfoIsRestricted() async throws {
        let table = FakeProcessTable(restrictedOwners: [1001: 0])
        let control = FakeProcessControl()
        let (svc, _, _) = try await makeService(table, control: control)
        await expectFailure(.denied) {
            _ = try await svc.handle(action: "proc.terminate", params: terminateParams(pid: 1001, startedAt: 100, force: true))
        }
        #expect(control.signals.isEmpty)
    }

    @Test func testTerminateUnknownPidNotFound() async throws {
        let control = FakeProcessControl()
        let (svc, _, _) = try await makeService(FakeProcessTable([]), control: control)
        await expectFailure(.notFound) {
            _ = try await svc.handle(action: "proc.terminate", params: terminateParams(pid: 999, startedAt: 1, force: false))
        }
        #expect(control.signals.isEmpty)
    }

    @Test(arguments: [(false, Int32(15)), (true, Int32(9))])
    func testTerminateSendsSIGTERMThenForceSIGKILL(force: Bool, sig: Int32) async throws {
        let table = FakeProcessTable([rawProc(1001, startedAt: 100)])
        let control = FakeProcessControl()
        let (svc, _, _) = try await makeService(table, control: control)
        let result = try await svc.handle(action: "proc.terminate", params: terminateParams(pid: 1001, startedAt: 100, force: force))
        #expect(result == Data("{}".utf8))
        #expect(control.signals.count == 1)
        #expect(control.signals.first?.sig == sig)
        #expect(control.signals.first?.pid == 1001)
    }

    @Test func testESRCHBetweenCheckAndKillIsNotFound() async throws {
        let table = FakeProcessTable([rawProc(1001, startedAt: 100)])
        let control = FakeProcessControl()
        control.failNextSignals(with: POSIXError(.ESRCH))
        let (svc, _, _) = try await makeService(table, control: control)
        await expectFailure(.notFound) {
            _ = try await svc.handle(action: "proc.terminate", params: terminateParams(pid: 1001, startedAt: 100, force: false))
        }
    }

    @Test func testOtherActionsAreNotMine() async throws {
        let (svc, _, _) = try await makeService(FakeProcessTable())
        #expect(try await svc.handle(action: "server.stop", params: Data("{}".utf8)) == nil)
    }

    @Test func testBadParamsIsBadRequest() async throws {
        let (svc, _, _) = try await makeService(FakeProcessTable())
        await expectFailure(.badRequest) {
            _ = try await svc.handle(action: "proc.terminate", params: Data("{\"pid\":\"x\"}".utf8))
        }
    }

    // MARK: live (gated)

    @Test(.enabled(if: live)) func testLiveListIncludesSelfWithPlausibleStartTime() throws {
        let table = LibprocTable()
        let me = getpid()
        let mine = try #require(try table.list().first { $0.pid == me })
        let now = Int(Date().timeIntervalSince1970)
        #expect(mine.startedAt <= now && mine.startedAt > now - 24 * 3600)
        #expect(mine.uid == getuid())
        let info = try #require(table.info(pid: me))
        #expect(info.startedAt == mine.startedAt && info.path == mine.path && info.comm == mine.comm)
    }
}

import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeClaude

private let t0 = 1_700_000_000          // ManualClock default start
private let allowedUsageKeys: Set<String> = ["v", "fiveHour", "sevenDay", "usedPct", "resetsAt", "asOf"]

private final class FakeMetrics: SessionMetricsUpdating, @unchecked Sendable {
    private let lock = NSLock()
    private var _got: [MetricsUpdate] = []
    var got: [MetricsUpdate] { lock.withLock { _got } }
    func update(_ u: MetricsUpdate) async { lock.withLock { _got.append(u) } }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.withLock { n } }
    func bump() { lock.withLock { n += 1 } }
}

private struct Rig {
    let hub: Hub
    let clock: ManualClock
    let shared: ClaudeShared
    let service: UsageService
    let paths: Paths
}

private func makeRig(paths: Paths? = nil, advance: Duration = .zero, metrics: SessionMetricsUpdating? = nil,
                     config: ConfigStore? = nil,
                     poller: UsageService.PollerSetting = .off) async throws -> Rig {
    let paths = try paths ?? makeTestPaths()
    let clock = ManualClock()
    clock.advance(by: advance)
    let shared = ClaudeShared(clock: clock)
    let hub = Hub(paths: paths, clock: clock)
    let service = UsageService(shared: shared, clock: clock, metrics: metrics, config: config, poller: poller)
    await service.start(hub: hub)
    return Rig(hub: hub, clock: clock, shared: shared, service: service, paths: paths)
}

private func usageSlice(_ hub: Hub) async throws -> UsageSlice {
    let env = try #require(await hub.snapshot()["usage"])
    #expect(env.status == .ok)
    return try JSONDecoder().decode(UsageSlice.self, from: JSONEncoder().encode(env.data))
}

private func payload(session: String = "s1", five: (Int, Int)? = nil, seven: (Int, Int)? = nil) -> JSONValue {
    func win(_ w: (Int, Int)) -> JSONValue { .object(["used_percentage": .int(w.0), "resets_at": .int(w.1)]) }
    var o: [String: JSONValue] = ["session_id": .string(session), "cwd": .string("/p")]
    var rl: [String: JSONValue] = [:]
    if let five { rl["five_hour"] = win(five) }
    if let seven { rl["seven_day"] = win(seven) }
    if !rl.isEmpty { o["rate_limits"] = .object(rl) }
    return .object(o)
}

@Suite struct UsageServiceTests {
    @Test func testNoneStateWhenNeverReported() async throws {
        let rig = try await makeRig()
        var s = try await usageSlice(rig.hub)
        #expect(s.source == .none && s.fiveHour == nil && s.sevenDay == nil && s.asOf == nil)
        await rig.service.statusline(statuslineIngest(payload()))      // statusline without rate_limits
        s = try await usageSlice(rig.hub)
        #expect(s.source == .none && s.asOf == nil)
        await rig.service.stop()
    }

    @Test func testSessionMetricsForwardedToUpdater() async throws {
        let fake = FakeMetrics()
        let rig = try await makeRig(metrics: fake)
        await rig.service.statusline(statuslineIngest(try statuslineFixture("full"), asOf: 100, pid: 77, tty: "/dev/ttys009"))
        #expect(fake.got.count == 1)
        let u = try #require(fake.got.first)
        #expect(u.sessionId == "00000000-0000-4000-8000-000000000000")
        #expect(u.claudePid == 77 && u.tty == "/dev/ttys009")
        #expect(u.cwd == "/Users/me/Dev/ledge/spikes/sandbox/s3")
        #expect(u.contextPct == 7 && u.tokensIn == 68337 && u.tokensOut == 4)
        #expect(u.costUsd == 0.3007522 && u.model == "Sonnet 5.5")
        await rig.service.stop()
    }

    @Test func testUnknownSessionCreatedFromStatusline() async throws {
        let rig = try await makeRig()               // default updater = the real registry of `shared`
        await rig.shared.attach(hub: rig.hub)
        await rig.service.statusline(statuslineIngest(try statuslineFixture("full"), pid: 77, tty: "/dev/ttys009"))
        let ok = await waitUntil { (try? await claudeSlice(rig.hub))?.sessions.isEmpty == false }
        #expect(ok)
        let s = try #require(try await claudeSlice(rig.hub).sessions.first)
        #expect(s.id == "00000000-0000-4000-8000-000000000000")
        #expect(s.status == .idle && s.terminal == .unknown)
        #expect(s.cwd == "/Users/me/Dev/ledge/spikes/sandbox/s3" && s.pid == 77 && s.tty == "/dev/ttys009")
        #expect(s.contextPct == 7)
        await rig.service.stop()
    }

    @Test func testStartRegistersSinkAndStopUnregisters() async throws {
        let rig = try await makeRig()
        #expect((rig.shared.statuslineSink as AnyObject?) === rig.service)
        await rig.service.stop()
        #expect(rig.shared.statuslineSink == nil)
    }

    @Test func testFreshestAsOfWinsPerWindow() async throws {
        let rig = try await makeRig()
        let r5 = t0 + 3600, r7 = t0 + 86400
        await rig.service.statusline(statuslineIngest(payload(session: "A", five: (40, r5), seven: (20, r7)), asOf: 100))
        await rig.service.statusline(statuslineIngest(payload(session: "B", five: (38, r5), seven: (21, r7)), asOf: 90))
        var s = try await usageSlice(rig.hub)
        #expect(s.fiveHour?.usedPct == 40 && s.sevenDay?.usedPct == 20)
        #expect(s.asOf == 100)
        await rig.service.statusline(statuslineIngest(payload(session: "B", five: (38, r5)), asOf: 110))   // five only
        s = try await usageSlice(rig.hub)
        #expect(s.fiveHour?.usedPct == 38 && s.sevenDay?.usedPct == 20)   // windows are independent
        #expect(s.asOf == 110)
        await rig.service.stop()
    }

    @Test func testMissingWindowKeepsPreviousNotZero() async throws {
        let rig = try await makeRig()
        await rig.service.statusline(statuslineIngest(payload(five: (40, t0 + 3600), seven: (20, t0 + 86400)), asOf: 100))
        await rig.service.statusline(statuslineIngest(payload(five: (41, t0 + 3600)), asOf: 105))
        await rig.service.statusline(statuslineIngest(payload(), asOf: 110))
        let s = try await usageSlice(rig.hub)
        #expect(s.fiveHour?.usedPct == 41)
        #expect(s.sevenDay == UsageWindow(usedPct: 20, resetsAt: t0 + 86400))
        #expect(s.source == .statusline && s.asOf == 105)
        await rig.service.stop()
    }

    @Test func testExpiredWindowDroppedOnThirtySecondTick() async throws {
        let rig = try await makeRig()
        await rig.service.statusline(statuslineIngest(payload(five: (40, t0 + 60), seven: (20, t0 + 86400)), asOf: 100))
        #expect(await waitUntil { rig.clock.sleeperCount >= 1 })
        rig.clock.advance(by: .seconds(90))
        #expect(await waitUntil { (try? await usageSlice(rig.hub))?.fiveHour == nil })
        var s = try await usageSlice(rig.hub)
        #expect(s.sevenDay?.usedPct == 20 && s.source == .statusline)
        #expect(await waitUntil { rig.clock.sleeperCount >= 1 })     // loop is sleeping again
        rig.clock.advance(by: .seconds(86400))
        #expect(await waitUntil { (try? await usageSlice(rig.hub))?.sevenDay == nil })
        s = try await usageSlice(rig.hub)
        #expect(s.source == .none && s.asOf == nil && s.fiveHour == nil)
        await rig.service.stop()
    }

    @Test func testIncomingWindowAlreadyExpiredIgnored() async throws {
        let rig = try await makeRig()
        await rig.service.statusline(statuslineIngest(payload(five: (40, t0 - 10), seven: (20, t0)), asOf: 100))
        let s = try await usageSlice(rig.hub)
        #expect(s.source == .none && s.fiveHour == nil && s.sevenDay == nil)
        await rig.service.stop()
    }

    @Test func testPersistsAndRestoresWithSourceStatusline() async throws {
        let first = try await makeRig()
        await first.service.statusline(statuslineIngest(payload(five: (40, t0 + 3600), seven: (20, t0 + 86400)), asOf: 100))
        await first.service.stop()
        let second = try await makeRig(paths: first.paths)
        let s = try await usageSlice(second.hub)
        #expect(s.source == .statusline && s.asOf == 100)
        #expect(s.fiveHour == UsageWindow(usedPct: 40, resetsAt: t0 + 3600))
        #expect(s.sevenDay == UsageWindow(usedPct: 20, resetsAt: t0 + 86400))
        await second.service.stop()
    }

    @Test func testRestoredExpiredWindowDropped() async throws {
        let first = try await makeRig()
        await first.service.statusline(statuslineIngest(payload(five: (40, t0 + 60), seven: (20, t0 + 86400)), asOf: 100))
        await first.service.stop()
        let second = try await makeRig(paths: first.paths, advance: .seconds(120))
        let s = try await usageSlice(second.hub)
        #expect(s.fiveHour == nil)
        #expect(s.sevenDay?.usedPct == 20 && s.source == .statusline)
        await second.service.stop()
    }

    @Test func testPersistCoalescedToOnePerFiveSeconds() async throws {
        let paths = try makeTestPaths()
        let writes = Counter()
        let config = ConfigStore(directory: paths.appSupport, beforeRename: { writes.bump() })
        let rig = try await makeRig(paths: paths, config: config)
        let r5 = t0 + 3600
        for (i, pct) in [10, 11, 12].enumerated() {
            await rig.service.statusline(statuslineIngest(payload(five: (pct, r5)), asOf: 101 + i))
        }
        #expect(writes.value == 1)
        #expect(await waitUntil { rig.clock.sleeperCount >= 2 })    // tick loop + trailing flush
        rig.clock.advance(by: .seconds(5))
        let usageFile = paths.appSupport.appendingPathComponent("usage.json")
        // The write counter advances before the atomic rename, so wait for the installed file.
        #expect(await waitUntil {
            guard let data = try? Data(contentsOf: usageFile),
                  let file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
            return (file["fiveHour"] as? [String: Any])?["usedPct"] as? Double == 12
        })
        #expect(writes.value == 2)
        await rig.service.stop()
    }

    @Test func testUsageFileContainsNoSessionDataOrPaths() async throws {
        let rig = try await makeRig()
        await rig.service.statusline(statuslineIngest(try statuslineFixture("spend-limit"), asOf: 100))
        // the fixture carries cwd, session id and transcript path; none of it may reach the file
        await rig.service.statusline(statuslineIngest(payload(five: (40, t0 + 3600), seven: (20, t0 + 86400)), asOf: 101))
        await rig.service.stop()
        let data = try Data(contentsOf: rig.paths.appSupport.appendingPathComponent("usage.json"))
        func keys(_ v: Any) -> Set<String> {
            if let d = v as? [String: Any] { return Set(d.keys).union(d.values.reduce(into: Set<String>()) { $0.formUnion(keys($1)) }) }
            return []
        }
        let found = keys(try JSONSerialization.jsonObject(with: data))
        #expect(!found.isEmpty && found.isSubset(of: allowedUsageKeys))
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("/") && !text.contains("s1") && !text.contains("spend"))
    }

    @Test func testSpendLimitNotInSlice() async throws {
        let rig = try await makeRig()
        await rig.service.statusline(statuslineIngest(try statuslineFixture("spend-limit"), asOf: 100))
        let env = try #require(await rig.hub.snapshot()["usage"])
        let json = String(decoding: try JSONEncoder().encode(env.data), as: UTF8.self)
        #expect(!json.contains("spend"))
        await rig.service.stop()
    }
}

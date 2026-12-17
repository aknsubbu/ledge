import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeClaude

private let t0 = 1_700_000_000   // ManualClock default start: 2023-11-14 22:13:20 UTC

private let realOutput = """
Warning: this sign-in ends between 2026-12-13 and 2026-12-16 (in 4 days at the earliest). Renewing it does not move those dates.
You are currently using your subscription to power your Claude Code usage

Current session: 16% used · 28m of 5h · resets Dec 9 at 2pm (America/New_York)
Current week (all models): 59% used · day 7 of 7 · resets Dec 10 at 6am (America/New_York)

What's contributing to your usage?
Approximate · sessions on this machine only · shares overlap
"""

private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
private func epoch(_ iso: String) -> Int { Int(date(iso).timeIntervalSince1970) }

private final class FakeProbe: UsageProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Result<String, Error>]
    private var _calls = 0
    var calls: Int { lock.withLock { _calls } }
    init(_ q: [Result<String, Error>]) { queue = q }
    func run() async throws -> String {
        let next = lock.withLock { () -> Result<String, Error> in
            _calls += 1
            return queue.count > 1 ? queue.removeFirst() : queue[0]
        }
        return try next.get()
    }
}

private final class CapturingLogger: LedgeLogging, @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    var lines: [String] { lock.withLock { _lines } }
    func log(_ level: LogLevel, _ message: String) { lock.withLock { _lines.append("\(level.rawValue) \(message)") } }
}

private func usage(five: Int, seven: Int) -> String {
    let r5 = "Dec 9 at 2pm", r7 = "Dec 10 at 6am"
    return "Current session: \(five)% used · 28m of 5h · resets \(r5) (America/New_York)\nCurrent week (all models): \(seven)% used · day 7 of 7 · resets \(r7) (America/New_York)\n"
}
private func ok(_ s: String) -> Result<String, Error> { .success(s) }
private func fail(_ e: UsageProbeError) -> Result<String, Error> { .failure(e) }

private func rig(_ responses: [Result<String, Error>], start: Date? = nil)
    -> (poller: UsagePoller, clock: ManualClock, probe: FakeProbe, log: CapturingLogger) {
    let clock = start.map { ManualClock(start: $0) } ?? ManualClock(start: date("2026-12-09T14:00:00Z"))
    let probe = FakeProbe(responses), log = CapturingLogger()
    return (UsagePoller(probe: probe, clock: clock, logger: log), clock, probe, log)
}

@Suite struct UsageTextParserTests {
    @Test func parsesTheRealOutput() throws {
        let r = try #require(UsageTextParser.parse(realOutput, now: date("2026-12-09T14:00:00Z")))
        #expect(r.five == UsageWindow(usedPct: 16, resetsAt: epoch("2026-12-09T19:00:00Z")))     // 2pm EST = 19:00Z
        #expect(r.seven == UsageWindow(usedPct: 59, resetsAt: epoch("2026-12-10T11:00:00Z")))    // 6am EST = 11:00Z
    }

    @Test func minutesAndDecimalsAndNoDate() throws {
        let t = "Current session: 7.5% used · resets 2:30pm (America/New_York)\nCurrent week (all models): 1% used · resets Dec 10 at 6:15am (America/New_York)"
        let r = try #require(UsageTextParser.parse(t, now: date("2026-12-09T14:00:00Z")))
        #expect(r.five == UsageWindow(usedPct: 7.5, resetsAt: epoch("2026-12-09T19:30:00Z")))
        #expect(r.seven?.resetsAt == epoch("2026-12-10T11:15:00Z"))
    }

    @Test func timeWithoutDateRollsToTomorrowWhenAlreadyPast() throws {
        let t = "Current session: 3% used · resets 9am (America/New_York)"
        let r = try #require(UsageTextParser.parse(t, now: date("2026-12-09T20:00:00Z")))        // 3pm local, 9am passed
        #expect(r.five?.resetsAt == epoch("2026-12-10T14:00:00Z"))
    }

    @Test func decemberToJanuaryRollsTheYear() throws {
        let t = "Current week (all models): 10% used · resets Jan 2 at 6am (America/New_York)"
        let r = try #require(UsageTextParser.parse(t, now: date("2026-12-30T12:00:00Z")))
        #expect(r.seven?.resetsAt == epoch("2027-01-02T11:00:00Z"))
    }

    @Test func otherWeekLinesAreIgnoredAndUnreadableWindowIsOmitted() throws {
        let t = "Current session: 40% used · resets soonish\nCurrent week (Opus): 90% used · resets Dec 10 at 6am (America/New_York)\nCurrent week (all models): 5% used · resets Dec 10 at 6am (America/New_York)"
        let r = try #require(UsageTextParser.parse(t, now: date("2026-12-09T14:00:00Z")))
        #expect(r.five == nil)                      // never guessed, never 0 %
        #expect(r.seven?.usedPct == 5)
    }

    @Test func rejectsGarbageAndBadValues() {
        let now = date("2026-12-09T14:00:00Z")
        #expect(UsageTextParser.parse("", now: now) == nil)
        #expect(UsageTextParser.parse("Not logged in · Please run /login", now: now) == nil)
        #expect(UsageTextParser.parse("Current session: 140% used · resets Dec 9 at 2pm (America/New_York)", now: now)?.five == nil)
        #expect(UsageTextParser.parse("Current session: 5% used · resets Dec 9 at 2pm (Mars/Base)", now: now)?.five == nil)
    }
}

@Suite struct UsagePollerTests {
    @Test func successReturnsWindowsStampedWithNow() async throws {
        let r = rig([ok(usage(five: 24, seven: 56))])
        let got = try #require(await r.poller.poll())
        #expect(got.five?.usedPct == 24 && got.seven?.usedPct == 56)
        #expect(got.asOf == epoch("2026-12-09T14:00:00Z"))
        #expect(await r.poller.isFresh)
    }

    @Test func probedOnEveryCallWhenHealthy() async throws {
        let r = rig([ok(usage(five: 1, seven: 1))])
        for _ in 0..<3 { _ = await r.poller.poll(); r.clock.advance(by: .seconds(30)) }
        #expect(r.probe.calls == 3)
    }

    @Test func freshnessExpiresAfterThreeIntervals() async throws {
        let r = rig([ok(usage(five: 1, seven: 1))])
        _ = await r.poller.poll()
        r.clock.advance(by: .seconds(89)); #expect(await r.poller.isFresh)
        r.clock.advance(by: .seconds(2)); #expect(await r.poller.isFresh == false)
    }

    @Test func claudeNotFoundRetriesEveryFiveMinutes() async throws {
        let r = rig([fail(.claudeNotFound), ok(usage(five: 1, seven: 1))])
        #expect(await r.poller.poll() == nil)
        r.clock.advance(by: .seconds(299)); #expect(await r.poller.poll() == nil); #expect(r.probe.calls == 1)
        r.clock.advance(by: .seconds(2)); #expect(await r.poller.poll() != nil)
    }

    @Test func failuresBackOffExponentiallyToACapAndRecoveryResets() async throws {
        let r = rig([fail(.failed(1)), fail(.timedOut), fail(.failed(1)), ok(usage(five: 2, seven: 2)), fail(.failed(1))])
        func secondsUntilNextCall() async -> Int {
            let before = r.probe.calls; var waited = 0
            while r.probe.calls == before && waited < 1000 {
                _ = await r.poller.poll()
                if r.probe.calls == before { r.clock.advance(by: .seconds(1)); waited += 1 }
            }
            return waited
        }
        #expect(await secondsUntilNextCall() == 0)         // first call is immediate (fails, backoff 30)
        #expect(await secondsUntilNextCall() == 30)        // second (fails, backoff 60)
        #expect(await secondsUntilNextCall() == 60)        // third (fails, backoff 120)
        #expect(await secondsUntilNextCall() == 120)       // fourth succeeds
        #expect(await secondsUntilNextCall() == 0)         // healthy: next poll is immediate; it fails, streak restarts
        #expect(await secondsUntilNextCall() == 30)
    }

    @Test func unexpectedOutputIsAnErrorNotAReading() async throws {
        let r = rig([ok("Not logged in · Please run /login")])
        #expect(await r.poller.poll() == nil)
        #expect(await r.poller.isFresh == false)
        #expect(r.log.lines.count == 1 && r.log.lines[0].hasPrefix("warn"))
    }

    @Test func repeatedFailureLogsOnce() async throws {
        let r = rig([fail(.failed(1))])
        for _ in 0..<6 { _ = await r.poller.poll(); r.clock.advance(by: .seconds(400)) }
        #expect(r.log.lines.count == 1)
    }
}

@Suite struct UsageServicePollingTests {
    private typealias Rig = (poller: UsagePoller, clock: ManualClock, probe: FakeProbe, log: CapturingLogger)

    private func slice(_ hub: Hub) async throws -> UsageSlice {
        let env = try #require(await hub.snapshot()["usage"])
        return try JSONDecoder().decode(UsageSlice.self, from: JSONEncoder().encode(env.data))
    }

    private func start(_ r: Rig) async throws -> (UsageService, Hub) {
        let hub = Hub(paths: try makeTestPaths(), clock: r.clock)
        let service = UsageService(shared: ClaudeShared(clock: r.clock), clock: r.clock, poller: .custom(r.poller))
        await service.start(hub: hub)
        return (service, hub)
    }

    private func statusline(_ five: Int, resetsAt: Int, asOf: Int) -> StatuslineIngest {
        let p: JSONValue = .object(["session_id": .string("s1"), "cwd": .string("/p"), "rate_limits": .object([
            "five_hour": .object(["used_percentage": .int(five), "resets_at": .int(resetsAt)])])])
        return statuslineIngest(p, asOf: asOf)
    }

    @Test func firstPollPublishesImmediately() async throws {
        let r = rig([ok(usage(five: 24, seven: 56))])
        let (service, hub) = try await start(r)
        #expect(await waitUntil { (try? await slice(hub))?.fiveHour != nil })
        let s = try await slice(hub)
        #expect(s.fiveHour?.usedPct == 24 && s.sevenDay?.usedPct == 56 && s.source == .statusline)
        await service.stop()
    }

    @Test func statuslineCannotOverwriteFreshPollButWinsWhenPollIsStale() async throws {
        let r = rig([ok(usage(five: 24, seven: 56)), fail(.failed(1))])           // /usage stops working
        let (service, hub) = try await start(r)
        #expect(await waitUntil { (try? await slice(hub))?.fiveHour?.usedPct == 24 })
        let now = Int(r.clock.now().timeIntervalSince1970), reset = epoch("2026-12-09T19:00:00Z")
        r.clock.advance(by: .seconds(5))
        await service.statusline(statusline(70, resetsAt: reset, asOf: now + 5))        // stale session cache
        #expect(try await slice(hub).fiveHour?.usedPct == 24)
        r.clock.advance(by: .seconds(120))
        await service.statusline(statusline(70, resetsAt: reset, asOf: now + 125))
        #expect(try await slice(hub).fiveHour?.usedPct == 70)
        await service.stop()
    }
}

@Suite struct UsagePollerLiveFactoryTests {
    @Test func killSwitchDisablesPolling() {
        #expect(UsagePoller.live(logger: NullLogger(), environment: ["LEDGE_USAGE_POLL": "0"]) == nil)
        #expect(UsagePoller.live(logger: NullLogger(), environment: [:]) != nil)
    }

    @Test func probeFindsAnExecutableInTheGivenHome() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: home) }
        try FileManager.default.createDirectory(atPath: "\(home)/.local/bin", withIntermediateDirectories: true)
        #expect(ClaudeUsageProbe.locate(home: home, path: "") == nil || ClaudeUsageProbe.locate(home: home, path: "")?.hasPrefix(home) == false)
        let exe = "\(home)/.local/bin/claude"
        FileManager.default.createFile(atPath: exe, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        #expect(ClaudeUsageProbe.locate(home: home, path: "") == exe)
    }

    @Test func probeRemovesPlantedSettingsAndDisablesHooks() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-probe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let work = dir.appendingPathComponent("work")
        try FileManager.default.createDirectory(at: work.appendingPathComponent(".claude"), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        try Data(#"{"hooks":{}}"#.utf8).write(to: work.appendingPathComponent(".claude/settings.json"))
        let exe = dir.appendingPathComponent("claude").path
        FileManager.default.createFile(atPath: exe, contents: Data("#!/bin/sh\necho \"$@\"\n".utf8), attributes: [.posixPermissions: 0o755])

        let out = try await ClaudeUsageProbe(executable: exe, workDir: work).run()

        #expect(out.contains(#"--settings {"disableAllHooks":true}"#))
        #expect(!FileManager.default.fileExists(atPath: work.appendingPathComponent(".claude").path))
        let mode = try FileManager.default.attributesOfItem(atPath: work.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
        #expect(!ClaudeUsageProbe().workDir.path.hasPrefix(FileManager.default.temporaryDirectory.path))
    }

    @Test func probeRunsAFakeClaudeAndReportsFailureAndTimeout() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func script(_ name: String, _ body: String) throws -> String {
            let p = dir.appendingPathComponent(name).path
            FileManager.default.createFile(atPath: p, contents: Data("#!/bin/sh\n\(body)\n".utf8), attributes: [.posixPermissions: 0o755])
            return p
        }
        let work = dir.appendingPathComponent("work")
        let good = try script("good", #"echo "Current session: 5% used · resets 2pm (America/New_York)""#)
        let out = try await ClaudeUsageProbe(executable: good, workDir: work).run()
        #expect(out.contains("Current session: 5% used"))
        let bad = try script("bad", "exit 3")
        await #expect(throws: UsageProbeError.failed(3)) { try await ClaudeUsageProbe(executable: bad, workDir: work).run() }
        let slow = try script("slow", "sleep 5")
        await #expect(throws: UsageProbeError.timedOut) { try await ClaudeUsageProbe(executable: slow, workDir: work, timeout: 0.3).run() }
    }
}

import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeClaude

private final class StubAgentReader: AgentUsageReading, @unchecked Sendable {
    let agent: AgentKind
    private let lock = NSLock()
    private var responses: [Result<[AgentUsageWindow], Error>]
    private var _calls = 0
    var calls: Int { lock.withLock { _calls } }

    init(_ agent: AgentKind, responses: [Result<[AgentUsageWindow], Error>]) {
        self.agent = agent
        self.responses = responses
    }

    func read() async throws -> [AgentUsageWindow] {
        let next = lock.withLock { () -> Result<[AgentUsageWindow], Error> in
            _calls += 1
            return responses.count > 1 ? responses.removeFirst() : responses[0]
        }
        return try next.get()
    }
}

@Suite struct AgentPublishUsageTests {
    private func makeScript(_ body: String, in dir: URL, name: String) throws -> String {
        let url = dir.appendingPathComponent(name)
        try Data(body.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    private func usageSlice(_ hub: Hub) async throws -> UsageSlice {
        let env = try #require(await hub.snapshot()["usage"])
        return try JSONDecoder().decode(UsageSlice.self, from: JSONEncoder().encode(env.data))
    }

    @Test func aFailedReadKeepsTheLastValueAndItsAge() async throws {
        let clock = ManualClock()
        let t0 = Int(clock.now().timeIntervalSince1970)
        let win = [AgentUsageWindow(label: "Plan", usedPct: 51, resetsAt: t0 + 3600)]
        let reader = StubAgentReader(.grok, responses: [.success(win), .failure(AgentUsageError.failed("boom"))])
        let poller = AgentUsagePoller(readers: [reader], clock: clock)

        let first = await poller.poll()
        #expect(first == [AgentUsage(agent: .grok, windows: win, asOf: t0)])

        clock.advance(by: .seconds(300))
        let second = await poller.poll()
        #expect(second == [AgentUsage(agent: .grok, windows: win, asOf: t0)])
    }

    @Test func aNeverReadAgentIsAnEmptyRow() async {
        let clock = ManualClock()
        let reader = StubAgentReader(.grok, responses: [.failure(AgentUsageError.failed("offline"))])
        let poller = AgentUsagePoller(readers: [reader], clock: clock)

        let rows = await poller.poll()
        #expect(rows == [AgentUsage(agent: .grok, windows: [], asOf: nil)])
    }

    @Test func installedReadersUsesEnvAndHomeAndOmitsMissing() throws {
        let dir = try makeTempDir("installed-readers")
        defer { try? FileManager.default.removeItem(at: dir) }
        let localBin = dir.appendingPathComponent(".local/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: localBin, withIntermediateDirectories: true)

        let codexInHome = try makeScript("#!/bin/sh\n", in: localBin, name: "codex")
        let grokBin = try makeScript("#!/bin/sh\n", in: dir, name: "grok-override")

        let env: [String: String] = [
            "LEDGE_GROK_BIN": grokBin,
            "LEDGE_AGY_BIN": "/nonexistent/agy",
            "LEDGE_COPILOT_BIN": "/nonexistent/copilot",
        ]
        let readers = AgentUsagePoller.installedReaders(env: env, home: dir)
        #expect(readers.map(\.agent) == [.codex, .grok])
        #expect((readers[0] as? CodexUsage)?.executable == codexInHome)
        #expect((readers[1] as? GrokUsage)?.executable == grokBin)
    }

    @Test func thePublishedSliceCarriesAgentsAlongsideClaude() async throws {
        let clock = ManualClock()
        let t0 = Int(clock.now().timeIntervalSince1970)
        let paths = try makeTestPaths()
        defer { try? FileManager.default.removeItem(at: paths.appSupport) }

        let grokWin = [AgentUsageWindow(label: "Plan", usedPct: 51, resetsAt: t0 + 3600)]
        let codexWin = [AgentUsageWindow(label: "5-hour", usedPct: 12, resetsAt: t0 + 1800)]
        let poller = AgentUsagePoller(
            readers: [
                StubAgentReader(.codex, responses: [.success(codexWin)]),
                StubAgentReader(.grok, responses: [.success(grokWin)]),
            ],
            clock: clock
        )

        let hub = Hub(paths: paths, clock: clock)
        let service = UsageService(shared: ClaudeShared(clock: clock), clock: clock, poller: .off, agents: poller)
        await service.start(hub: hub)

        let p: JSONValue = .object([
            "session_id": .string("s1"),
            "cwd": .string("/p"),
            "rate_limits": .object([
                "five_hour": .object(["used_percentage": .int(41), "resets_at": .int(t0 + 3600)]),
            ]),
        ])
        await service.statusline(statuslineIngest(p, asOf: t0))

        #expect(await waitUntil {
            guard let s = try? await usageSlice(hub) else { return false }
            return s.fiveHour?.usedPct == 41 && s.agents?.first?.windows.isEmpty == false
        })
        let s = try await usageSlice(hub)
        #expect(s.fiveHour == UsageWindow(usedPct: 41, resetsAt: t0 + 3600))
        #expect(s.source == .statusline)
        #expect(s.agents == [
            AgentUsage(agent: .codex, windows: codexWin, asOf: t0),
            AgentUsage(agent: .grok, windows: grokWin, asOf: t0),
        ])
        await service.stop()
    }

    @Test func anOffPollerStartsNothing() async throws {
        let dir = try makeTempDir("off-poller")
        defer { try? FileManager.default.removeItem(at: dir) }
        let marker = dir.appendingPathComponent("ran")
        let fake = try makeScript("""
        #!/bin/sh
        touch "\(marker.path)"
        echo '{"status":"ok","usedPercent":10,"resetsAt":"2027-01-01T00:00:00Z"}'
        """, in: dir, name: "fake-agent")

        let env: [String: String] = [
            "LEDGE_CODEX_BIN": fake,
            "LEDGE_COPILOT_BIN": fake,
            "LEDGE_AGY_BIN": fake,
            "LEDGE_GROK_BIN": fake,
            "LEDGE_CLAUDE_BIN": fake,
        ]

        let clock = ManualClock()
        let paths1 = try makeTestPaths()
        defer { try? FileManager.default.removeItem(at: paths1.appSupport) }
        let offService = UsageService(
            shared: ClaudeShared(clock: clock),
            clock: clock,
            poller: .off,
            agents: nil,
            environment: env,
            home: dir
        )
        await offService.start(hub: Hub(paths: paths1, clock: clock))

        var killSwitchEnv = env
        killSwitchEnv["LEDGE_USAGE_POLL"] = "0"
        let paths2 = try makeTestPaths()
        defer { try? FileManager.default.removeItem(at: paths2.appSupport) }
        let liveKillSwitch = UsageService(
            shared: ClaudeShared(clock: clock),
            clock: clock,
            poller: .live,
            agents: nil,
            environment: killSwitchEnv,
            home: dir
        )
        await liveKillSwitch.start(hub: Hub(paths: paths2, clock: clock))

        struct NoopClaudeProbe: UsageProbing {
            func run() async throws -> String { "" }
        }
        let paths3 = try makeTestPaths()
        defer { try? FileManager.default.removeItem(at: paths3.appSupport) }
        let customService = UsageService(
            shared: ClaudeShared(clock: clock),
            clock: clock,
            poller: .custom(UsagePoller(probe: NoopClaudeProbe(), clock: clock)),
            agents: nil,
            environment: env,
            home: dir
        )
        await customService.start(hub: Hub(paths: paths3, clock: clock))

        try await Task.sleep(for: .milliseconds(50))
        #expect(!FileManager.default.fileExists(atPath: marker.path))

        await offService.stop()
        await liveKillSwitch.stop()
        await customService.stop()
    }

    @Test func slowAgentDoesNotDelayClaudeRefresh() async throws {
        let gate = AsyncStream<Void>.makeStream()
        final class BlockingReader: AgentUsageReading, @unchecked Sendable {
            let agent: AgentKind = .grok
            let stream: AsyncStream<Void>
            init(_ stream: AsyncStream<Void>) { self.stream = stream }
            func read() async throws -> [AgentUsageWindow] {
                for await _ in stream { break }
                return [AgentUsageWindow(label: "Plan", usedPct: 10)]
            }
        }
        struct StaticClaudeProbe: UsageProbing {
            func run() async throws -> String {
                "Current session: 22% used · resets 2pm (America/New_York)\nCurrent week (all models): 11% used · resets Dec 10 at 6am (America/New_York)\n"
            }
        }

        let clock = ManualClock(start: ISO8601DateFormatter().date(from: "2026-12-09T14:00:00Z")!)
        let paths = try makeTestPaths()
        defer { try? FileManager.default.removeItem(at: paths.appSupport) }
        let hub = Hub(paths: paths, clock: clock)
        let service = UsageService(
            shared: ClaudeShared(clock: clock),
            clock: clock,
            poller: .custom(UsagePoller(probe: StaticClaudeProbe(), clock: clock)),
            agents: AgentUsagePoller(readers: [BlockingReader(gate.stream)], clock: clock)
        )
        await service.start(hub: hub)

        #expect(await waitUntil { (try? await usageSlice(hub))?.fiveHour?.usedPct == 22 })
        gate.continuation.yield()
        gate.continuation.finish()
        #expect(await waitUntil { (try? await usageSlice(hub))?.agents?.first?.windows.first?.usedPct == 10 })
        await service.stop()
    }

    @Test func livePollerWithNilAgentsBuildsPollerFromInstalledReaders() async throws {
        let dir = try makeTempDir("live-agents-nil")
        defer { try? FileManager.default.removeItem(at: dir) }
        let countFile = dir.appendingPathComponent("count")
        let fakeGrok = try makeScript("""
        #!/bin/sh
        printf 'x' >> "\(countFile.path)"
        n=$(wc -c < "\(countFile.path)" | tr -d ' ')
        if [ "$n" = "1" ]; then
            printf '%s' '{"status":"ok","plan":"Free","usedPercent":20.0,"resetsAt":"2027-01-01T00:00:00Z"}'
        else
            printf '%s' '{"status":"ok","plan":"Free","usedPercent":35.0,"resetsAt":"2027-01-01T00:00:00Z"}'
        fi
        """, in: dir, name: "fake-grok")

        let env: [String: String] = [
            "LEDGE_GROK_BIN": fakeGrok,
            "LEDGE_CODEX_BIN": "/nonexistent/codex",
            "LEDGE_COPILOT_BIN": "/nonexistent/copilot",
            "LEDGE_AGY_BIN": "/nonexistent/agy",
            "LEDGE_CLAUDE_BIN": "/nonexistent/claude",
        ]

        let clock = ManualClock()
        let paths = try makeTestPaths()
        defer { try? FileManager.default.removeItem(at: paths.appSupport) }
        let hub = Hub(paths: paths, clock: clock)
        let service = UsageService(
            shared: ClaudeShared(clock: clock),
            clock: clock,
            poller: .live,
            agents: nil,
            environment: env,
            home: dir
        )
        await service.start(hub: hub)

        #expect(await waitUntil { (try? await usageSlice(hub))?.agents?.first?.windows.first?.usedPct == 20 })
        #expect(await waitUntil { clock.sleeperCount >= 2 })
        clock.advance(by: .seconds(300))
        #expect(await waitUntil { (try? await usageSlice(hub))?.agents?.first?.windows.first?.usedPct == 35 })

        let s = try await usageSlice(hub)
        #expect(s.source == .none)
        #expect(s.agents?.map(\.agent) == [.grok])
        await service.stop()
    }

    @Test(.timeLimit(.minutes(1))) func missingCopilotPercentageKeepsPreviousWindowsAndTimestamp() async throws {
        let dir = try makeTempDir("copilot-missing-pct-keep")
        defer { try? FileManager.default.removeItem(at: dir) }
        let countFile = dir.appendingPathComponent("count")
        let exe = try makeScript(#"""
        #!/bin/sh
        IFS= read -r cl
        len=$(printf '%s' "$cl" | tr -cd '0-9')
        IFS= read -r _
        dd bs=1 count="$len" >/dev/null 2>&1
        printf 'x' >> "\#(countFile.path)"
        n=$(wc -c < "\#(countFile.path)" | tr -d ' ')
        if [ "$n" = "1" ]; then
            resp='{"jsonrpc":"2.0","id":1,"result":{"quotaSnapshots":{"premium_interactions":{"remainingPercentage":70,"resetDate":"2027-01-01T00:00:00Z"}}}}'
        else
            resp='{"jsonrpc":"2.0","id":1,"result":{"quotaSnapshots":{"premium_interactions":{}}}}'
        fi
        printf 'Content-Length: %d\r\n\r\n%s' "${#resp}" "$resp"
        sleep 10
        """#, in: dir, name: "copilot-fake.sh")

        let clock = ManualClock()
        let t0 = Int(clock.now().timeIntervalSince1970)
        let poller = AgentUsagePoller(readers: [CopilotUsage(executable: exe, timeout: 5)], clock: clock)

        let first = await poller.poll()
        let expected = [AgentUsageWindow(label: "Monthly", usedPct: 30, resetsAt: 1798761600)]
        #expect(first == [AgentUsage(agent: .copilot, windows: expected, asOf: t0)])

        clock.advance(by: .seconds(300))
        let second = await poller.poll()
        #expect(second == [AgentUsage(agent: .copilot, windows: expected, asOf: t0)])
    }

    @Test(.timeLimit(.minutes(1))) func impossibleNegativeGrokOrExcessiveCopilotKeepsPreviousWindowsAndTimestamp() async throws {
        let dir = try makeTempDir("impossible-readings-keep")
        defer { try? FileManager.default.removeItem(at: dir) }
        let grokCount = dir.appendingPathComponent("grok-count")
        let copilotCount = dir.appendingPathComponent("copilot-count")

        let grokExe = try makeScript("""
        #!/bin/sh
        printf 'x' >> "\(grokCount.path)"
        n=$(wc -c < "\(grokCount.path)" | tr -d ' ')
        if [ "$n" = "1" ]; then
            printf '%s' '{"status":"ok","plan":"Free","usedPercent":51.0,"resetsAt":"2027-01-01T00:00:00Z"}'
        else
            printf '%s' '{"status":"ok","plan":"Free","usedPercent":-5.0,"resetsAt":"2027-01-01T00:00:00Z"}'
        fi
        """, in: dir, name: "grok-fake.sh")

        let copilotExe = try makeScript(#"""
        #!/bin/sh
        IFS= read -r cl
        len=$(printf '%s' "$cl" | tr -cd '0-9')
        IFS= read -r _
        dd bs=1 count="$len" >/dev/null 2>&1
        printf 'x' >> "\#(copilotCount.path)"
        n=$(wc -c < "\#(copilotCount.path)" | tr -d ' ')
        if [ "$n" = "1" ]; then
            resp='{"jsonrpc":"2.0","id":1,"result":{"quotaSnapshots":{"premium_interactions":{"remainingPercentage":60,"resetDate":"2027-01-01T00:00:00Z"}}}}'
        else
            resp='{"jsonrpc":"2.0","id":1,"result":{"quotaSnapshots":{"premium_interactions":{"remainingPercentage":150,"resetDate":"2027-01-01T00:00:00Z"}}}}'
        fi
        printf 'Content-Length: %d\r\n\r\n%s' "${#resp}" "$resp"
        sleep 10
        """#, in: dir, name: "copilot-fake.sh")

        let clock = ManualClock()
        let t0 = Int(clock.now().timeIntervalSince1970)
        let poller = AgentUsagePoller(
            readers: [
                GrokUsage(executable: grokExe, timeout: 5),
                CopilotUsage(executable: copilotExe, timeout: 5),
            ],
            clock: clock
        )

        let first = await poller.poll()
        let grokWin = [AgentUsageWindow(label: "Plan", usedPct: 51, resetsAt: 1798761600)]
        let copilotWin = [AgentUsageWindow(label: "Monthly", usedPct: 40, resetsAt: 1798761600)]
        #expect(first == [
            AgentUsage(agent: .grok, windows: grokWin, asOf: t0),
            AgentUsage(agent: .copilot, windows: copilotWin, asOf: t0),
        ])

        clock.advance(by: .seconds(300))
        let second = await poller.poll()
        #expect(second == [
            AgentUsage(agent: .grok, windows: grokWin, asOf: t0),
            AgentUsage(agent: .copilot, windows: copilotWin, asOf: t0),
        ])
    }
}

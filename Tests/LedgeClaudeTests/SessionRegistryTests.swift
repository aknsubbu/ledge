import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeClaude

@Suite struct SessionRegistryTests {
    @Test(arguments: [
        ("/dev/ttys002", "/dev/ttys002"), ("ttys002", "/dev/ttys002"), (" ttys12 ", "/dev/ttys12"),
        ("/dev/tty", nil), ("/dev/ttys", nil), ("ttys00x", nil), ("/dev/ttys002/../x", nil), ("", nil), ("??", nil),
    ] as [(String, String?)]) func testTtyNormalisedToDevPrefix(input: String, expected: String?) {
        #expect(TTY.normalise(input) == expected)
        #expect(TTY.normalise(nil) == nil)
    }

    @Test func testIngestStoresNormalisedTty() async throws {
        let shared = ClaudeShared(clock: ManualClock(), logger: LogSpy(), git: FakeGit())
        _ = await shared.registry.ingest(hookIngest("SessionStart", ts: 1, tty: "ttys002"))
        #expect(await shared.registry.session(id: "s1")?.tty == "/dev/ttys002")
        _ = await shared.registry.ingest(hookIngest("SessionStart", session: "s2", ts: 1, tty: "garbage"))
        #expect(await shared.registry.session(id: "s2")?.tty == nil)
    }

    @Test func testSliceOrderNeedsYouWorkingDoneIdleThenRecent() async throws {
        let clock = ManualClock()
        let hub = Hub(paths: try makeTestPaths())
        let shared = ClaudeShared(clock: clock, logger: LogSpy(), git: FakeGit())
        await shared.attach(hub: hub)
        func s(_ id: String, _ ev: String) async { _ = await shared.registry.ingest(hookIngest(ev, session: id, ts: 10, tool: "Bash", input: bash("x"))); clock.advance(by: .seconds(1)) }
        await s("idleOld", "SessionStart"); await s("done", "Stop"); await s("work1", "UserPromptSubmit"); await s("work2", "UserPromptSubmit")
        await s("idleNew", "SessionStart")
        _ = await shared.registry.ingest(hookIngest("Notification", session: "idleOld", ts: 20, extra: ["notification_type": .string("permission_prompt")]))
        await shared.registry.flush()
        let ids = try await claudeSlice(hub).sessions.map(\.id)
        #expect(ids == ["idleOld", "work2", "work1", "done", "idleNew"])
    }

    @Test func approvalCwdAndToolNameAreSanitised() async throws {
        let shared = ClaudeShared(clock: ManualClock(), logger: LogSpy(), git: FakeGit())
        _ = await shared.registry.ingest(hookIngest("PermissionRequest", ts: 1, cwd: "/p/\u{202E}gpj", tool: "Ba\u{202E}sh", input: bash("ls")))
        let approval = try #require(await shared.broker.approvals().first)
        #expect(!approval.cwd.unicodeScalars.contains("\u{202E}"))
        #expect(!approval.tool.unicodeScalars.contains("\u{202E}"))
    }

    @Test func sessionProjectNameIsSanitised() async throws {
        let shared = ClaudeShared(clock: ManualClock(), logger: LogSpy(), git: FakeGit())
        _ = await shared.registry.ingest(hookIngest("SessionStart", ts: 1, cwd: "/p/na\u{202E}gpj"))
        let project = try #require(await shared.registry.session(id: "s1")?.project)
        #expect(!project.unicodeScalars.contains("\u{202E}"))
    }
}

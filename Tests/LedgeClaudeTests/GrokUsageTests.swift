import Darwin
import Foundation
import Testing
import LedgeProto
@testable import LedgeClaude

@Suite struct GrokUsageTests {
    private func makeScript(_ body: String, in dir: URL, name: String = "grok-fake.sh") throws -> String {
        let url = dir.appendingPathComponent(name)
        try Data(body.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    @Test func grokGivesOnePlanWindow() throws {
        let out = Data(#"{"status":"ok","plan":"Free","usedPercent":51.0,"resetsAt":"2027-01-01T00:00:00Z"}"#.utf8)
        #expect(try GrokUsage.parse(out) == [AgentUsageWindow(label: "Plan", usedPct: 51, resetsAt: 1798761600)])
    }

    @Test func plainTextIsAnErrorNotZeroPercent() {
        #expect(throws: (any Error).self) { try GrokUsage.parse(Data("Usage limits are managed by your team.".utf8)) }
    }

    @Test func nonOkStatusThrows() {
        let out = Data(#"{"status":"error","usedPercent":0}"#.utf8)
        #expect(throws: AgentUsageError.self) { try GrokUsage.parse(out) }
    }

    @Test func clampsOveragePercentTo100() throws {
        let out = Data(#"{"status":"ok","plan":"Free","usedPercent":112.5,"resetsAt":"2027-01-01T00:00:00Z"}"#.utf8)
        #expect(try GrokUsage.parse(out) == [AgentUsageWindow(label: "Plan", usedPct: 100, resetsAt: 1798761600)])
    }

    @Test func agentKindIsGrok() {
        #expect(GrokUsage(executable: "/nonexistent").agent == .grok)
    }

    @Test func readsUsageFromGrokCLI() async throws {
        let dir = try makeTempDir("grok-ok")
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = try makeScript("""
        #!/bin/sh
        if [ "$*" != "usage --json" ]; then exit 2; fi
        printf '%s' '{"status":"ok","plan":"Free","usedPercent":51.0,"resetsAt":"2027-01-01T00:00:00Z"}'
        """, in: dir)

        let windows = try await GrokUsage(executable: exe, timeout: 5).read()
        #expect(windows == [AgentUsageWindow(label: "Plan", usedPct: 51, resetsAt: 1798761600)])
    }

    @Test func aFailingGrokExitThrows() async throws {
        let dir = try makeTempDir("grok-err")
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = try makeScript("""
        #!/bin/sh
        echo "not logged in" >&2
        exit 1
        """, in: dir)

        await #expect(throws: AgentUsageError.self) {
            _ = try await GrokUsage(executable: exe, timeout: 5).read()
        }
    }

    @Test func aSilentGrokTimesOutAndIsKilled() async throws {
        let dir = try makeTempDir("grok-timeout")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pidFile = dir.appendingPathComponent("pid")
        let exe = try makeScript("""
        #!/bin/sh
        echo $$ > "\(pidFile.path)"
        exec sleep 60
        """, in: dir)

        await #expect(throws: AgentUsageError.timedOut) {
            _ = try await GrokUsage(executable: exe, timeout: 0.5).read()
        }
        let pidText = try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = try #require(pid_t(pidText))
        #expect(kill(pid, 0) != 0)
    }
}

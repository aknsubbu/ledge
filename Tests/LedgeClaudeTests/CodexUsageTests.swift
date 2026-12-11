import Darwin
import Foundation
import Testing
import LedgeProto
@testable import LedgeClaude

@Suite struct CodexUsageTests {
    private func makeScript(_ body: String, in dir: URL, name: String = "codex-fake.sh") throws -> String {
        let url = dir.appendingPathComponent(name)
        try Data(body.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    @Test func codexGivesBothWindows() throws {
        let w = try CodexUsage.parse(parseJSON(#"{"rateLimits":{"primary":{"usedPercent":12,"windowDurationMins":300,"resetsAt":1798000000},"secondary":{"usedPercent":8,"windowDurationMins":10080,"resetsAt":1798500000}}}"#))
        #expect(w == [AgentUsageWindow(label: "5-hour", usedPct: 12, resetsAt: 1798000000),
                      AgentUsageWindow(label: "Weekly", usedPct: 8, resetsAt: 1798500000)])
    }

    @Test func clampsOveragePercentTo100() throws {
        let w = try CodexUsage.parse(parseJSON(#"{"rateLimits":{"primary":{"usedPercent":104,"windowDurationMins":300}}}"#))
        #expect(w == [AgentUsageWindow(label: "5-hour", usedPct: 100, resetsAt: nil)])
    }

    @Test func dropsNonFinitePercent() throws {
        let nanResult = JSONValue.object([
            "rateLimits": .object([
                "primary": .object(["usedPercent": .double(.nan), "windowDurationMins": .int(300)]),
                "secondary": .object(["usedPercent": .double(-.infinity), "windowDurationMins": .int(10080)]),
            ]),
        ])
        #expect(try CodexUsage.parse(nanResult).isEmpty)
    }

    @Test func agentKindIsCodex() {
        #expect(CodexUsage(executable: "/nonexistent").agent == .codex)
    }

    @Test func readsRateLimitsFromAppServer() async throws {
        let dir = try makeTempDir("codex-ok")
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = try makeScript("""
        #!/bin/sh
        if [ "$1" != "app-server" ]; then exit 2; fi
        IFS= read -r l1 || exit 3
        case "$l1" in *'"method":"initialize"'*) ;; *) exit 4 ;; esac
        printf '{"id":1,"result":{}}\\n'
        IFS= read -r l2 || exit 5
        case "$l2" in *'"method":"initialized"'*) ;; *) exit 6 ;; esac
        IFS= read -r l3 || exit 7
        case "$l3" in *'"method":"account/rateLimits/read"'*) ;; *) exit 8 ;; esac
        printf '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":12,"windowDurationMins":300,"resetsAt":1798000000},"secondary":{"usedPercent":8,"windowDurationMins":10080,"resetsAt":1798500000}}}}\\n'
        sleep 10
        """, in: dir)

        let windows = try await CodexUsage(executable: exe, timeout: 5).read()
        #expect(windows == [
            AgentUsageWindow(label: "5-hour", usedPct: 12, resetsAt: 1798000000),
            AgentUsageWindow(label: "Weekly", usedPct: 8, resetsAt: 1798500000),
        ])
    }

    @Test func aMissingWindowIsLeftOutNotShownAsZero() async throws {
        let dir = try makeTempDir("codex-missing")
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = try makeScript("""
        #!/bin/sh
        IFS= read -r _
        printf '{"id":1,"result":{}}\\n'
        IFS= read -r _
        IFS= read -r _
        printf '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1798000000}}}}\\n'
        sleep 10
        """, in: dir)

        let windows = try await CodexUsage(executable: exe, timeout: 5).read()
        #expect(windows == [AgentUsageWindow(label: "5-hour", usedPct: 25, resetsAt: 1798000000)])
    }

    @Test func anErrorReplyThrows() async throws {
        let dir = try makeTempDir("codex-err")
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = try makeScript("""
        #!/bin/sh
        IFS= read -r _
        printf '{"id":1,"result":{}}\\n'
        IFS= read -r _
        IFS= read -r _
        printf '{"id":2,"error":{"code":-32000,"message":"auth required"}}\\n'
        sleep 10
        """, in: dir)

        await #expect(throws: AgentUsageError.self) {
            _ = try await CodexUsage(executable: exe, timeout: 5).read()
        }
    }

    @Test func aSilentProgramTimesOutAndIsKilled() async throws {
        let dir = try makeTempDir("codex-timeout")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pidFile = dir.appendingPathComponent("pid")
        let exe = try makeScript("""
        #!/bin/sh
        echo $$ > "\(pidFile.path)"
        exec sleep 60
        """, in: dir)

        await #expect(throws: AgentUsageError.timedOut) {
            _ = try await CodexUsage(executable: exe, timeout: 0.5).read()
        }
        let pidText = try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = try #require(pid_t(pidText))
        #expect(kill(pid, 0) != 0)
    }
}

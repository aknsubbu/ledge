import Darwin
import Foundation
import Testing
import LedgeProto
@testable import LedgeClaude

@Suite struct CopilotUsageTests {
    private func makeScript(_ body: String, in dir: URL, name: String = "copilot-fake.sh") throws -> String {
        let url = dir.appendingPathComponent(name)
        try Data(body.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    @Test func copilotTurnsRemainingIntoUsed() throws {
        let w = try CopilotUsage.parse(parseJSON(#"{"quotaSnapshots":{"premium_interactions":{"remainingPercentage":70,"resetDate":"2027-01-01T00:00:00Z"}}}"#))
        #expect(w == [AgentUsageWindow(label: "Monthly", usedPct: 30, resetsAt: 1798761600)])
    }

    @Test func clampsOverageRemainingNegativeTo100() throws {
        let w = try CopilotUsage.parse(parseJSON(#"{"quotaSnapshots":{"premium_interactions":{"remainingPercentage":-12}}}"#))
        #expect(w == [AgentUsageWindow(label: "Monthly", usedPct: 100, resetsAt: nil)])
    }

    @Test func dropsNonFiniteRemaining() throws {
        let infResult = JSONValue.object([
            "quotaSnapshots": .object([
                "premium_interactions": .object(["remainingPercentage": .double(.infinity)]),
            ]),
        ])
        #expect(try CopilotUsage.parse(infResult).isEmpty)
    }

    @Test func agentKindIsCopilot() {
        #expect(CopilotUsage(executable: "/nonexistent").agent == .copilot)
    }

    @Test func readsQuotaFromStdioServer() async throws {
        let dir = try makeTempDir("copilot-ok")
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = try makeScript(#"""
        #!/bin/sh
        if [ "$*" != "--headless --stdio --no-auto-update" ]; then exit 2; fi
        IFS= read -r cl || exit 3
        len=$(printf '%s' "$cl" | tr -cd '0-9')
        IFS= read -r _ || exit 4
        body=$(dd bs=1 count="$len" 2>/dev/null)
        case "$body" in *'"method":"account.getQuota"'*) ;; *) exit 5 ;; esac
        resp='{"jsonrpc":"2.0","id":1,"result":{"quotaSnapshots":{"premium_interactions":{"remainingPercentage":70,"resetDate":"2027-01-01T00:00:00Z"}}}}'
        printf 'Content-Length: %d\r\n\r\n%s' "${#resp}" "$resp"
        sleep 10
        """#, in: dir)

        let windows = try await CopilotUsage(executable: exe, timeout: 5).read()
        #expect(windows == [AgentUsageWindow(label: "Monthly", usedPct: 30, resetsAt: 1798761600)])
    }

    @Test func aMissingWindowIsLeftOutNotShownAsZero() async throws {
        let dir = try makeTempDir("copilot-missing")
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = try makeScript(#"""
        #!/bin/sh
        IFS= read -r cl
        len=$(printf '%s' "$cl" | tr -cd '0-9')
        IFS= read -r _
        dd bs=1 count="$len" >/dev/null 2>&1
        resp='{"jsonrpc":"2.0","id":1,"result":{"quotaSnapshots":{}}}'
        printf 'Content-Length: %d\r\n\r\n%s' "${#resp}" "$resp"
        sleep 10
        """#, in: dir)

        let windows = try await CopilotUsage(executable: exe, timeout: 5).read()
        #expect(windows.isEmpty)
    }

    @Test func anErrorReplyThrows() async throws {
        let dir = try makeTempDir("copilot-err")
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = try makeScript(#"""
        #!/bin/sh
        IFS= read -r cl
        len=$(printf '%s' "$cl" | tr -cd '0-9')
        IFS= read -r _
        dd bs=1 count="$len" >/dev/null 2>&1
        resp='{"jsonrpc":"2.0","id":1,"error":{"code":-32000,"message":"unauthorized"}}'
        printf 'Content-Length: %d\r\n\r\n%s' "${#resp}" "$resp"
        sleep 10
        """#, in: dir)

        await #expect(throws: AgentUsageError.self) {
            _ = try await CopilotUsage(executable: exe, timeout: 5).read()
        }
    }

    @Test func aSilentProgramTimesOutAndIsKilled() async throws {
        let dir = try makeTempDir("copilot-timeout")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pidFile = dir.appendingPathComponent("pid")
        let exe = try makeScript("""
        #!/bin/sh
        echo $$ > "\(pidFile.path)"
        exec sleep 60
        """, in: dir)

        await #expect(throws: AgentUsageError.timedOut) {
            _ = try await CopilotUsage(executable: exe, timeout: 0.5).read()
        }
        let pidText = try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = try #require(pid_t(pidText))
        #expect(kill(pid, 0) != 0)
    }

    @Test func aReplySplitAcrossReadsIsReassembled() async throws {
        let dir = try makeTempDir("copilot-split")
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = try makeScript(#"""
        #!/bin/sh
        IFS= read -r cl
        len=$(printf '%s' "$cl" | tr -cd '0-9')
        IFS= read -r _
        dd bs=1 count="$len" >/dev/null 2>&1
        resp='{"jsonrpc":"2.0","id":1,"result":{"quotaSnapshots":{"premium_interactions":{"remainingPercentage":55,"resetDate":"2027-01-01T00:00:00Z"}}}}'
        printf 'Content-Length: '
        sleep 0.05
        printf '%d\r\n' "${#resp}"
        sleep 0.05
        printf '\r\n%s' "$(printf '%s' "$resp" | cut -c1-40)"
        sleep 0.05
        printf '%s' "$(printf '%s' "$resp" | cut -c41-)"
        sleep 10
        """#, in: dir)

        let windows = try await CopilotUsage(executable: exe, timeout: 5).read()
        #expect(windows == [AgentUsageWindow(label: "Monthly", usedPct: 45, resetsAt: 1798761600)])
    }

    @Test(.timeLimit(.minutes(1))) func handlesContentLengthAndContentTypeSeparatedByCRLF() async throws {
        let dir = try makeTempDir("copilot-crlf-headers")
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = try makeScript(#"""
        #!/bin/sh
        IFS= read -r cl
        len=$(printf '%s' "$cl" | tr -cd '0-9')
        IFS= read -r _
        dd bs=1 count="$len" >/dev/null 2>&1
        resp='{"jsonrpc":"2.0","id":1,"result":{"quotaSnapshots":{"premium_interactions":{"remainingPercentage":70,"resetDate":"2027-01-01T00:00:00Z"}}}}'
        printf 'Content-Length: %d\r\nContent-Type: application/vscode-jsonrpc; charset=utf-8\r\n\r\n%s' "${#resp}" "$resp"
        sleep 10
        """#, in: dir)

        let windows = try await CopilotUsage(executable: exe, timeout: 5).read()
        #expect(windows == [AgentUsageWindow(label: "Monthly", usedPct: 30, resetsAt: 1798761600)])
    }

    @Test(.timeLimit(.minutes(1))) func handlesContentTypeBeforeContentLengthSeparatedByCRLF() async throws {
        let dir = try makeTempDir("copilot-ct-first")
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = try makeScript(#"""
        #!/bin/sh
        IFS= read -r cl
        len=$(printf '%s' "$cl" | tr -cd '0-9')
        IFS= read -r _
        dd bs=1 count="$len" >/dev/null 2>&1
        resp='{"jsonrpc":"2.0","id":1,"result":{"quotaSnapshots":{"premium_interactions":{"remainingPercentage":70,"resetDate":"2027-01-01T00:00:00Z"}}}}'
        printf 'Content-Type: application/vscode-jsonrpc; charset=utf-8\r\nContent-Length: %d\r\n\r\n%s' "${#resp}" "$resp"
        sleep 10
        """#, in: dir)

        let windows = try await CopilotUsage(executable: exe, timeout: 5).read()
        #expect(windows == [AgentUsageWindow(label: "Monthly", usedPct: 30, resetsAt: 1798761600)])
    }

    @Test(.timeLimit(.minutes(1))) func noisyStdoutOverflowsAndKillsProbe() async throws {
        let dir = try makeTempDir("copilot-overflow")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pidFile = dir.appendingPathComponent("pid")
        let exe = try makeScript("""
        #!/bin/sh
        echo $$ > "\(pidFile.path)"
        printf 'Content-Length: 10485760\\r\\n\\r\\n'
        dd if=/dev/zero bs=1048576 count=5 2>/dev/null
        sleep 3
        """, in: dir)

        var caught: AgentUsageError?
        do {
            _ = try await CopilotUsage(executable: exe, timeout: 1.5).read()
        } catch let error as AgentUsageError {
            caught = error
        }
        guard case .failed = caught else {
            Issue.record("expected failed error on overflow, got \(String(describing: caught))")
            return
        }
        let pidText = try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = try #require(pid_t(pidText))
        #expect(kill(pid, 0) != 0)
    }
}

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
            _ = try await GrokUsage(executable: exe, timeout: 3).read()
        }
        let pidText = try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = try #require(pid_t(pidText))
        #expect(kill(pid, 0) != 0)
    }

    @Test(.timeLimit(.minutes(1))) func negativeUsedPercentThrows() {
        let out = Data(#"{"status":"ok","plan":"Free","usedPercent":-5.0,"resetsAt":"2027-01-01T00:00:00Z"}"#.utf8)
        #expect(throws: AgentUsageError.self) { try GrokUsage.parse(out) }
    }

    @Test(.timeLimit(.minutes(1))) func noisyStdoutOverflowsAndKillsProbe() async throws {
        let dir = try makeTempDir("grok-overflow")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pidFile = dir.appendingPathComponent("pid")
        let exe = try makeScript("""
        #!/bin/sh
        echo $$ > "\(pidFile.path)"
        dd if=/dev/zero bs=1048576 count=5 2>/dev/null
        sleep 3
        """, in: dir)

        var caught: AgentUsageError?
        do {
            _ = try await GrokUsage(executable: exe, timeout: 1.5).read()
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

    @Test(.timeLimit(.minutes(1))) func timeoutKillsChildProcessInGroupWithoutKillingSelf() async throws {
        let dir = try makeTempDir("grok-pgroup-timeout")
        defer { try? FileManager.default.removeItem(at: dir) }
        let parentPidFile = dir.appendingPathComponent("parent.pid")
        let childPidFile = dir.appendingPathComponent("child.pid")
        let exe = try makeScript("""
        #!/bin/sh
        echo $$ > "\(parentPidFile.path)"
        (trap '' TERM; exec sleep 10) &
        echo $! > "\(childPidFile.path)"
        wait
        """, in: dir)

        var childPidToClean: pid_t?
        defer {
            if let childPidToClean, kill(childPidToClean, 0) == 0 {
                kill(childPidToClean, SIGKILL)
            }
        }

        await #expect(throws: AgentUsageError.timedOut) {
            _ = try await GrokUsage(executable: exe, timeout: 3).read()
        }
        let parentPid = try #require(pid_t(String(contentsOf: parentPidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        let childPid = try #require(pid_t(String(contentsOf: childPidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        childPidToClean = childPid

        #expect(getpgid(childPid) != getpgrp())
        #expect(kill(parentPid, 0) != 0)
        // The grandchild is not ours to collect, so its id answers until the system does.
        #expect(await waitUntil { kill(childPid, 0) != 0 })
    }

    @Test(.timeLimit(.minutes(1))) func cancellationKillsChildProcessInGroup() async throws {
        let dir = try makeTempDir("grok-pgroup-cancel")
        defer { try? FileManager.default.removeItem(at: dir) }
        let parentPidFile = dir.appendingPathComponent("parent.pid")
        let childPidFile = dir.appendingPathComponent("child.pid")
        let exe = try makeScript("""
        #!/bin/sh
        echo $$ > "\(parentPidFile.path)"
        (trap '' TERM; exec sleep 10) &
        echo $! > "\(childPidFile.path)"
        wait
        """, in: dir)

        var childPidToClean: pid_t?
        defer {
            if let childPidToClean, kill(childPidToClean, 0) == 0 {
                kill(childPidToClean, SIGKILL)
            }
        }

        let task = Task {
            try await GrokUsage(executable: exe, timeout: 2).read()
        }
        let spawned = await waitUntil {
            guard let text = try? String(contentsOf: childPidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) else {
                return false
            }
            return pid_t(text) != nil
        }
        #expect(spawned)
        let parentPid = try #require(pid_t(String(contentsOf: parentPidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        let childPid = try #require(pid_t(String(contentsOf: childPidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        childPidToClean = childPid
        #expect(getpgid(childPid) != getpgrp())

        task.cancel()
        _ = await task.result

        #expect(kill(parentPid, 0) != 0)
        // The grandchild is not ours to collect, so its id answers until the system does.
        #expect(await waitUntil { kill(childPid, 0) != 0 })
    }
}

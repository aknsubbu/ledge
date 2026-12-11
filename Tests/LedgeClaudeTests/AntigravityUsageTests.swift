import Darwin
import Foundation
import Testing
import LedgeProto
@testable import LedgeClaude

@Suite struct AntigravityUsageTests {
    private func makeScript(_ body: String, in dir: URL, name: String = "agy-fake.sh") throws -> String {
        let url = dir.appendingPathComponent(name)
        try Data(body.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    @Test func antigravityGivesFiveHourThenWeekly() throws {
        let out = Data(#"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.75,"reset_time":"2027-01-01T00:00:00Z"},{"window":"5h","remaining_fraction":1,"reset_time":"2027-01-01T00:00:00Z"}]}]}}}"#.utf8)
        #expect(try AntigravityUsage.parse(out).map(\.label) == ["5-hour", "Weekly"])
        #expect(try AntigravityUsage.parse(out).map(\.usedPct) == [0, 25])
    }

    @Test func plainTextIsAnErrorNotZeroPercent() {
        #expect(throws: (any Error).self) { try AntigravityUsage.parse(Data("Please sign in".utf8)) }
    }

    @Test func clampsOveragePercentTo100() throws {
        let out = Data(#"{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":-0.25,"reset_time":"2027-01-01T00:00:00Z"}]}]}}}"#.utf8)
        #expect(try AntigravityUsage.parse(out) == [AgentUsageWindow(label: "5-hour", usedPct: 100, resetsAt: 1798761600)])
    }

    @Test func multipleGroupsPrefixLabelsWithGroupName() throws {
        let out = Data(#"{"command":{"data":{"groups":[{"name":"Gemini","buckets":[{"window":"weekly","remaining_fraction":0.5,"reset_time":"2027-01-01T00:00:00Z"},{"window":"5h","remaining_fraction":0.9,"reset_time":"2027-01-01T00:00:00Z"}]},{"name":"Claude","buckets":[{"window":"5h","remaining_fraction":0.25,"reset_time":"2027-01-01T00:00:00Z"}]}]}}}"#.utf8)
        let windows = try AntigravityUsage.parse(out)
        #expect(windows.map(\.label) == ["Gemini 5-hour", "Gemini Weekly", "Claude 5-hour"])
        #expect(windows.map(\.usedPct).count == 3)
        #expect(abs(windows[0].usedPct - 10) < 0.0001)
        #expect(abs(windows[1].usedPct - 50) < 0.0001)
        #expect(abs(windows[2].usedPct - 75) < 0.0001)
    }

    @Test func agentKindIsAntigravity() {
        #expect(AntigravityUsage(executable: "/nonexistent").agent == .antigravity)
    }

    @Test func anOldAgyIsNeverAskedForUsage() async throws {
        let dir = try makeTempDir("agy-old")
        defer { try? FileManager.default.removeItem(at: dir) }
        let marker = dir.appendingPathComponent("ran-usage")
        let exe = try makeScript("""
        #!/bin/sh
        if [ "$1" = "--version" ]; then
            echo "1.1.10"
            exit 0
        fi
        if [ "$1" = "-p" ]; then
            touch "\(marker.path)"
        fi
        exit 0
        """, in: dir)

        await #expect(throws: AgentUsageError.unsupportedVersion) {
            _ = try await AntigravityUsage(executable: exe, timeout: 5).read()
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func unparseableVersionNeverAsksForUsage() async throws {
        let dir = try makeTempDir("agy-bad-ver")
        defer { try? FileManager.default.removeItem(at: dir) }
        let marker = dir.appendingPathComponent("ran-usage")
        let exe = try makeScript("""
        #!/bin/sh
        if [ "$1" = "--version" ]; then
            echo "unknown"
            exit 0
        fi
        if [ "$1" = "-p" ]; then
            touch "\(marker.path)"
        fi
        exit 0
        """, in: dir)

        await #expect(throws: AgentUsageError.unsupportedVersion) {
            _ = try await AntigravityUsage(executable: exe, timeout: 5).read()
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func readsUsageFromValidAgyVersion() async throws {
        let dir = try makeTempDir("agy-ok")
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = try makeScript("""
        #!/bin/sh
        if [ "$1" = "--version" ]; then
            echo "agy 1.1.11"
            exit 0
        fi
        if [ "$*" != "-p /usage --output-format json" ]; then exit 2; fi
        printf '%s' '{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.75,"reset_time":"2027-01-01T00:00:00Z"},{"window":"5h","remaining_fraction":1,"reset_time":"2027-01-01T00:00:00Z"}]}]}}}'
        """, in: dir)

        let windows = try await AntigravityUsage(executable: exe, timeout: 5).read()
        #expect(windows == [
            AgentUsageWindow(label: "5-hour", usedPct: 0, resetsAt: 1798761600),
            AgentUsageWindow(label: "Weekly", usedPct: 25, resetsAt: 1798761600),
        ])
    }

    @Test func aSilentAgyTimesOutAndIsKilled() async throws {
        let dir = try makeTempDir("agy-timeout")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pidFile = dir.appendingPathComponent("pid")
        let exe = try makeScript("""
        #!/bin/sh
        echo $$ > "\(pidFile.path)"
        exec sleep 60
        """, in: dir)

        await #expect(throws: AgentUsageError.timedOut) {
            _ = try await AntigravityUsage(executable: exe, timeout: 0.5).read()
        }
        let pidText = try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = try #require(pid_t(pidText))
        #expect(kill(pid, 0) != 0)
    }

    @Test(.timeLimit(.minutes(1))) func failedVersionCommandNeverAsksForUsage() async throws {
        let dir = try makeTempDir("agy-ver-exit1")
        defer { try? FileManager.default.removeItem(at: dir) }
        let marker = dir.appendingPathComponent("ran-usage")
        let exe = try makeScript("""
        #!/bin/sh
        if [ "$1" = "--version" ]; then
            echo "agy 1.1.11"
            exit 1
        fi
        if [ "$1" = "-p" ]; then
            touch "\(marker.path)"
        fi
        exit 0
        """, in: dir)

        await #expect(throws: AgentUsageError.unsupportedVersion) {
            _ = try await AntigravityUsage(executable: exe, timeout: 5).read()
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test(.timeLimit(.minutes(1))) func updateNoticeWithNewerVersionNeverQualifiesOldAgy() async throws {
        let dir = try makeTempDir("agy-ver-notice")
        defer { try? FileManager.default.removeItem(at: dir) }
        let marker = dir.appendingPathComponent("ran-usage")
        let exe = try makeScript("""
        #!/bin/sh
        if [ "$1" = "--version" ]; then
            printf 'Update available: 1.1.12\\n'
            exit 0
        fi
        if [ "$1" = "-p" ]; then
            touch "\(marker.path)"
        fi
        exit 0
        """, in: dir)

        await #expect(throws: AgentUsageError.unsupportedVersion) {
            _ = try await AntigravityUsage(executable: exe, timeout: 5).read()
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test(.timeLimit(.minutes(1))) func oldVersionWithUpdateNoticeNeverAsksForUsage() async throws {
        let dir = try makeTempDir("agy-old-with-notice")
        defer { try? FileManager.default.removeItem(at: dir) }
        let marker = dir.appendingPathComponent("ran-usage")
        let exe = try makeScript("""
        #!/bin/sh
        if [ "$1" = "--version" ]; then
            printf 'Update available: 1.1.12\\nagy 1.1.10\\n'
            exit 0
        fi
        if [ "$1" = "-p" ]; then
            touch "\(marker.path)"
        fi
        exit 0
        """, in: dir)

        await #expect(throws: AgentUsageError.unsupportedVersion) {
            _ = try await AntigravityUsage(executable: exe, timeout: 5).read()
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test(.timeLimit(.minutes(1))) func versionLineWithExtraTokensIsRejected() {
        #expect(!AntigravityUsage.isSupportedVersion("agy 1.1.11 (beta)"))
        #expect(!AntigravityUsage.isSupportedVersion("1.1.11.0"))
        #expect(!AntigravityUsage.isSupportedVersion("agy 1.1.10\n1.1.12"))
        #expect(AntigravityUsage.isSupportedVersion("1.1.11"))
        #expect(AntigravityUsage.isSupportedVersion("agy 1.1.11\nUpdate available: 1.1.12"))
    }
}

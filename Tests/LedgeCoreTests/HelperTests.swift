import Foundation
import Testing
@testable import LedgeCore

@Suite struct DisplayChooserTests {
    let small = ScreenInfo(id: 1, name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                           visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875), isMain: true)
    let big = ScreenInfo(id: 2, name: "Sidecar", frame: CGRect(x: 1440, y: 0, width: 2518, height: 1836),
                         visibleFrame: CGRect(x: 1440, y: 0, width: 2518, height: 1836), isMain: false)
    let mid = ScreenInfo(id: 3, name: "Studio", frame: CGRect(x: 4000, y: 0, width: 2560, height: 1440),
                         visibleFrame: CGRect(x: 4000, y: 0, width: 2560, height: 1440), isMain: false)

    @Test func testNamedTargetWins() {
        #expect(DisplayChooser.pick(target: "Built-in", screens: [small, big, mid])?.id == 1)
        #expect(DisplayChooser.pick(target: "Studio", screens: [small, big, mid])?.id == 3)
    }

    @Test func testMissingTargetFallsBackToLargestNonLedge() {
        #expect(DisplayChooser.pick(target: nil, screens: [small, big, mid])?.id == 2)
        #expect(DisplayChooser.pick(target: "Gone", screens: [small, mid])?.id == 3)
        #expect(DisplayChooser.pick(target: nil, screens: []) == nil)
    }
}

@Suite struct ManualClockTests {
    @Test func testSleepResumesOnAdvance() async throws {
        let clock = ManualClock()
        let start = clock.now()
        let done = Flag()
        let t = Task { try await clock.sleep(for: .seconds(15)); done.set() }
        while clock.sleeperCount < 1 { await Task.yield() }
        clock.advance(by: .seconds(14))
        try await Task.sleep(for: .milliseconds(30))
        #expect(!done.value)
        clock.advance(by: .seconds(1))
        try await t.value
        #expect(done.value)
        #expect(clock.now().timeIntervalSince(start) == 15)
    }

    @Test func testCancelledSleepThrows() async throws {
        let clock = ManualClock()
        let t = Task { try await clock.sleep(for: .seconds(60)) }
        while clock.sleeperCount < 1 { await Task.yield() }
        t.cancel()
        await #expect(throws: CancellationError.self) { try await t.value }
        #expect(clock.sleeperCount == 0)
    }

    final class Flag: @unchecked Sendable {
        private let lock = NSLock(); private var v = false
        func set() { lock.withLock { v = true } }
        var value: Bool { lock.withLock { v } }
    }
}

@Suite struct ProcessCommandRunnerTests {
    @Test func testCapturesStdoutStderrAndStatus() async throws {
        let r = try await ProcessCommandRunner().run("/bin/sh", ["-c", "echo out; echo err 1>&2; exit 3"], timeout: 5)
        #expect(r.status == 3)
        #expect(String(decoding: r.stdout, as: UTF8.self) == "out\n")
        #expect(String(decoding: r.stderr, as: UTF8.self) == "err\n")
    }

    @Test func testTimeoutKillsChild() async throws {
        let dir = try makeTempDir()
        let pidFile = dir.appendingPathComponent("pid").path
        let began = Date()
        await #expect(throws: CommandError.self) {
            _ = try await ProcessCommandRunner().run("/bin/sh", ["-c", "echo $$ > \(pidFile); exec sleep 30"], timeout: 0.4)
        }
        #expect(Date().timeIntervalSince(began) < 5)
        let pid = try #require(Int32(String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        var gone = false
        for _ in 0..<50 {
            if kill(pid, 0) != 0 && errno == ESRCH { gone = true; break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(gone)
    }

    @Test func testMissingExecutableThrows() async {
        await #expect(throws: CommandError.self) {
            _ = try await ProcessCommandRunner().run("/nonexistent/bin", [], timeout: 1)
        }
    }

    @Test func testCancellationWaitsForChildWithClosedPipes() async throws {
        let marker = try makeTempDir().appendingPathComponent("started")
        let child = Task {
            try await ProcessCommandRunner().run(
                "/bin/sh", ["-c", "exec >&- 2>&-; printf ready > \"$1\"; exec sleep 30", "sh", marker.path],
                timeout: 2
            )
        }
        defer { child.cancel() }
        for _ in 0..<100 {
            if FileManager.default.fileExists(atPath: marker.path) { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(FileManager.default.fileExists(atPath: marker.path))
        child.cancel()
        let result = try await child.value
        #expect(result.status == SIGTERM)
    }

    @Test func testFakeRunnerRecordsCallsAndReturnsScriptedResult() async throws {
        let fake = FakeCommandRunner { exe, args in
            CommandResult(status: 0, stdout: Data("\(exe) \(args.joined(separator: " "))".utf8), stderr: Data())
        }
        let r = try await fake.run("/usr/bin/pmset", ["sleepnow"], timeout: 1)
        #expect(String(decoding: r.stdout, as: UTF8.self) == "/usr/bin/pmset sleepnow")
        #expect(fake.calls.count == 1)
        #expect(fake.calls[0].exe == "/usr/bin/pmset")
    }
}

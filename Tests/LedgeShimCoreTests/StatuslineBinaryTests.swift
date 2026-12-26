import Testing
import Foundation
import Darwin
import LedgeProto

/// Black-box tests of `.build/debug/ledge-statusline`.
@Suite(.serialized) struct StatuslineBinaryTests {
    static let sample = Data(#"{"session_id":"s","cwd":"/tmp"}"#.utf8)

    /// Runs `/bin/sh -c command` directly, the reference for byte-identical passthrough.
    func direct(_ command: String, stdin: Data = Data(), env: [String: String]) throws -> (Data, Int32, TimeInterval) {
        let t0 = DispatchTime.now().uptimeNanoseconds
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", command]
        p.environment = env
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardInput = inp
        try p.run()
        try inp.fileHandleForWriting.write(contentsOf: stdin)
        try inp.fileHandleForWriting.close()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (data, p.terminationStatus, Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9)
    }

    func shim(_ dir: TempDir, original: String?, stdin: Data = StatuslineBinaryTests.sample, extra: [String: String] = [:]) throws -> ShimResult {
        if let original { try dir.writeOriginalStatusline(["type": "command", "command": original]) }
        return try ShimProcess.run("ledge-statusline", env: ShimProcess.env(home: dir, extra: extra), stdin: stdin)
    }

    /// (original command, exact bytes it prints). Expected bytes are literal because Foundation's `Process`
    /// NFD-normalises argv, so a `Process`-run reference would differ for non-ASCII commands.
    @Test(arguments: [
        ("printf 'ok\\n'", "ok\n"),
        ("printf '\\033[32mok\\033[0m\\n'", "\u{1B}[32mok\u{1B}[0m\n"),
        ("printf 'h\u{E9}llo \u{65E5}\u{672C} \u{1F600}\\n'", "h\u{E9}llo \u{65E5}\u{672C} \u{1F600}\n"),
        ("printf abc", "abc"),
    ])
    func testGoldenBytePassthrough(_ command: String, _ output: String) throws {
        let dir = TempDir(); defer { dir.cleanup() }
        let r = try shim(dir, original: command)
        #expect(r.stdout == Data(output.utf8), "got \(Array(r.stdout))")
        #expect(r.status == 0)
        #expect(r.stderr.isEmpty)
    }

    @Test func originalIsToldItIsAlreadyWrapped() throws {
        let dir = try TempDir()
        let r = try shim(dir, original: #"printf %s "$LEDGE_STATUSLINE_WRAPPED""#)
        #expect(r.stdout == Data("1".utf8))
    }

    @Test func aNestedWrapperDoesNotRunTheOriginalAgain() throws {
        let dir = try TempDir()
        let r = try shim(dir, original: "printf ran", extra: ["LEDGE_STATUSLINE_WRAPPED": "1"])
        #expect(r.stdout.isEmpty)
        #expect(r.status == 0)
    }

    @Test func testStdinReachesOriginalByteIdentical() throws {
        let dir = TempDir(); defer { dir.cleanup() }
        var bytes = [UInt8](repeating: 0, count: 8 * 1024 * 1024)
        for i in 0..<bytes.count { bytes[i] = UInt8.random(in: 0...255) }
        let input = Data(bytes)
        let r = try shim(dir, original: "cat", stdin: input)
        #expect(r.stdout == input)   // no deadlock, nothing lost
        #expect(r.status == 0)
    }

    @Test func testEnvIdentical() throws {
        let dir = TempDir(); defer { dir.cleanup() }
        let r = try shim(dir, original: #"printf %s "$LEDGE_TEST_VAR""#, extra: ["LEDGE_TEST_VAR": "héllo 42"])
        #expect(String(decoding: r.stdout, as: UTF8.self) == "héllo 42")
    }

    @Test func testSIGPIPEDispositionNotInherited() throws {
        // the shim ignores SIGPIPE for itself; the original must still see the default
        let dir = TempDir(); defer { dir.cleanup() }
        let sig = try shim(dir, original: "sh -c 'kill -PIPE $$; echo alive'")
        #expect(!String(decoding: sig.stdout, as: UTF8.self).contains("alive"))
    }

    @Test func testOriginalFailureKeepsExitCodeAndStdout() throws {
        let dir = TempDir(); defer { dir.cleanup() }
        let r = try shim(dir, original: "printf x; exit 7")
        #expect(r.stdout == Data("x".utf8))
        #expect(r.status == 7)
    }

    @Test func testNoOriginalPrintsNothingExitsZero() throws {
        for setup in [
            { (_: TempDir) throws in },   // missing file
            { try $0.writeOriginalStatuslineRaw("not json") },
            { try $0.writeOriginalStatusline(["type": "text", "command": "echo hi"]) },
            { try $0.writeOriginalStatusline(["type": "command", "command": "  "]) },
            { try $0.writeOriginalStatusline(["type": "command"]) },
        ] as [(TempDir) throws -> Void] {
            let dir = TempDir(); defer { dir.cleanup() }
            try setup(dir)
            let r = try shim(dir, original: nil)
            #expect(r.stdout.isEmpty)
            #expect(r.status == 0)
            #expect(r.stderr.isEmpty)
        }
    }

    @Test func testInvalidJSONStdinStillRunsOriginal() throws {
        let dir = TempDir(); defer { dir.cleanup() }
        let s = FakeIngestServer(socketPath: dir.socketPath, mode: .reply204)
        try s.start(); defer { s.stop() }
        let r = try shim(dir, original: "cat", stdin: Data("garbage, not json".utf8))
        #expect(String(decoding: r.stdout, as: UTF8.self) == "garbage, not json")
        usleep(50_000)
        #expect(s.requests.isEmpty)
    }

    @Test func testIngestPostedConcurrentlyWithCap() throws {
        let dir = TempDir(); defer { dir.cleanup() }
        let s = FakeIngestServer(socketPath: dir.socketPath, mode: .silent)
        try s.start(); defer { s.stop() }
        let command = "sleep 0.3; printf done"
        let (expected, _, base) = try direct(command, env: ShimProcess.env(home: dir))
        let r = try shim(dir, original: command)
        #expect(r.stdout == expected, "got \(Array(r.stdout)) expected \(Array(expected))")
        #expect(r.elapsed < base + promptExit, "shim \(r.elapsed) vs original \(base)")
        #expect(s.waitForRequests(1))
        #expect(s.requests.count == 1)
        #expect(s.requests.first?.path == "/ingest/statusline")
    }

    @Test func testNoOriginalStillIngestsWithinCap() throws {
        let dir = TempDir(); defer { dir.cleanup() }
        let s = FakeIngestServer(socketPath: dir.socketPath, mode: .silent)
        try s.start(); defer { s.stop() }
        let r = try ShimProcess.run("ledge-statusline", env: ShimProcess.env(home: dir), stdin: Self.sample)
        #expect(r.stdout.isEmpty && r.status == 0)
        #expect(r.elapsed < promptExit, "elapsed \(r.elapsed)")
        #expect(s.waitForRequests(1))
        #expect(s.requests.count == 1)
    }

    @Test func testSIGTERMForwardedToOriginal() throws {
        let dir = TempDir(); defer { dir.cleanup() }
        let pidFile = dir.path + "/child.pid"
        try dir.writeOriginalStatusline(["type": "command", "command": "echo $$ > \(pidFile); exec sleep 30"])
        let (p, _, _) = try ShimProcess.start("ledge-statusline", env: ShimProcess.env(home: dir), stdin: Self.sample)
        var childPid: pid_t = 0
        for _ in 0..<200 {
            if let s = try? String(contentsOfFile: pidFile, encoding: .utf8), let n = pid_t(s.trimmingCharacters(in: .whitespacesAndNewlines)) { childPid = n; break }
            usleep(10_000)
        }
        #expect(childPid > 0)
        let t0 = Date()
        kill(p.processIdentifier, SIGTERM)
        p.waitUntilExit()
        #expect(Date().timeIntervalSince(t0) < promptExit)
        // A killed process stays visible until it is collected.
        var tries = 0
        while kill(childPid, 0) == 0, tries < 300 { usleep(10_000); tries += 1 }
        #expect(kill(childPid, 0) != 0)   // original is gone
        if childPid > 0 { kill(childPid, SIGKILL) }
    }

    @Test func testIngestPayloadIsStatuslineShape() throws {
        let dir = TempDir(); defer { dir.cleanup() }
        let s = FakeIngestServer(socketPath: dir.socketPath, mode: .reply204)
        try s.start(); defer { s.stop() }
        let fixture = try ShimBinary.fixture("statusline/full.json")
        let r = try shim(dir, original: "cat >/dev/null", stdin: fixture)
        #expect(r.status == 0)
        #expect(s.waitForRequests(1))
        let req = try #require(s.requests.first)
        #expect(req.path == "/ingest/statusline")
        let ingest = try JSONDecoder().decode(StatuslineIngest.self, from: req.body)
        #expect(try ingest.decodedPayload().sessionId == "00000000-0000-4000-8000-000000000000")
        #expect(ingest.ts > 1_700_000_000_000_000_000)
    }
}

// MARK: - Gated perf budget (release build: LEDGE_LIVE_TESTS=1 LEDGE_SHIM_BIN_DIR=.build/release swift test --filter testLivePerfBudget)

@Suite(.serialized) struct ShimPerfTests {
    static func spawnWait(_ exe: String, _ args: [String], env: [String: String], stdinFile: String) -> Double {
        var fa: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&fa)
        posix_spawn_file_actions_addopen(&fa, 0, stdinFile, O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0)
        defer { posix_spawn_file_actions_destroy(&fa) }
        let argv: [UnsafeMutablePointer<CChar>?] = ([exe] + args).map { strdup($0) } + [nil]
        let envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        let t0 = DispatchTime.now().uptimeNanoseconds
        var pid: pid_t = 0
        guard posix_spawn(&pid, exe, &fa, nil, argv, envp) == 0 else { return .infinity }
        var st: Int32 = 0
        waitpid(pid, &st, 0)
        return Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
    }
    static func p95(_ xs: [Double]) -> Double { xs.sorted()[Int(Double(xs.count) * 0.95)] }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
    func testLivePerfBudget() throws {
        let dir = TempDir(); defer { dir.cleanup() }
        let input = dir.path + "/in.json"
        try Data(#"{"session_id":"x","hook_event_name":"Stop","pad":"\#(String(repeating: "a", count: 1500))"}"#.utf8).write(to: URL(fileURLWithPath: input))
        let env = ShimProcess.env(home: dir)
        let hook = ShimBinary.path("ledge-hook"), line = ShimBinary.path("ledge-statusline")
        let runs = 200

        let s = FakeIngestServer(socketPath: dir.socketPath, mode: .reply204)
        try s.start()
        for _ in 0..<10 { _ = Self.spawnWait(hook, ["Stop"], env: env, stdinFile: input) }
        let up = (0..<runs).map { _ in Self.spawnWait(hook, ["Stop"], env: env, stdinFile: input) }
        s.stop()
        let down = (0..<runs).map { _ in Self.spawnWait(hook, ["Stop"], env: env, stdinFile: input) }

        try dir.writeOriginalStatusline(["type": "command", "command": "cat >/dev/null"])
        let s2 = FakeIngestServer(socketPath: dir.socketPath, mode: .reply204)
        try s2.start(); defer { s2.stop() }
        let bare = (0..<runs).map { _ in Self.spawnWait("/bin/sh", ["-c", "cat >/dev/null"], env: env, stdinFile: input) }
        let wrapped = (0..<runs).map { _ in Self.spawnWait(line, [], env: env, stdinFile: input) }
        let added = Self.p95(wrapped) - Self.p95(bare)
        print("PERF hook up p95 \(Self.p95(up)) ms, down p95 \(Self.p95(down)) ms, statusline added p95 \(added) ms (wrapped \(Self.p95(wrapped)), bare \(Self.p95(bare)))")
        #expect(Self.p95(up) < 30)
        #expect(Self.p95(down) < 50)
        #expect(added < 40)
    }
}

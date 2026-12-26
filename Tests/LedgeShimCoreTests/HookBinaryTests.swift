import Testing
import Foundation
import Darwin
import LedgeProto

/// Black-box tests of `.build/debug/ledge-hook`. Every run sets LEDGE_HOME to a short temp dir.
@Suite(.serialized) struct HookBinaryTests {
    static let stopPayload = Data(#"{"session_id":"x","hook_event_name":"Stop"}"#.utf8)
    static let permPayload = Data(#"{"session_id":"x","hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"ls"}}"#.utf8)
    static let allowJSON = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#

    func withServer(_ mode: FakeMode, _ body: (FakeIngestServer, TempDir) throws -> Void) throws {
        let dir = TempDir()
        let s = FakeIngestServer(socketPath: dir.socketPath, mode: mode)
        try s.start()
        defer { s.stop(); dir.cleanup() }
        try body(s, dir)
    }

    func hook(_ dir: TempDir, _ event: String, stdin: Data?, extra: [String: String] = [:]) throws -> ShimResult {
        let r = try ShimProcess.run("ledge-hook", args: [event], env: ShimProcess.env(home: dir, extra: extra), stdin: stdin)
        #expect(r.stderr.isEmpty, "stderr: \(String(decoding: r.stderr, as: UTF8.self))")   // testNeverWritesStderr, every scenario
        #expect(r.status == 0)
        return r
    }

    // MARK: bounds

    @Test func testNoSocketExitsZeroEmptyPromptly() throws {
        try withServer(.missing) { _, dir in
            let r = try hook(dir, "PermissionRequest", stdin: Self.permPayload)
            #expect(r.stdout.isEmpty)
            #expect(r.elapsed < promptExit, "elapsed \(r.elapsed)")
        }
    }

    @Test func testStaleSocketFileExitsZeroEmptyPromptly() throws {
        try withServer(.stale) { s, dir in
            #expect(FileManager.default.fileExists(atPath: s.socketPath))
            let r = try hook(dir, "PermissionRequest", stdin: Self.permPayload)
            #expect(r.stdout.isEmpty)
            #expect(r.elapsed < promptExit, "elapsed \(r.elapsed)")
        }
    }

    @Test func testAcceptingButSilentNonDecisionEventReturnsPromptly() throws {
        // AMENDED (S5): waits at most 20 ms for the reply (exact timing is ShimIOTests.testNonDecisionEventTimesOutAt20ms)
        try withServer(.silent) { s, dir in
            let r = try hook(dir, "Stop", stdin: Self.stopPayload)
            #expect(r.stdout.isEmpty)
            #expect(r.elapsed < promptExit, "elapsed \(r.elapsed)")
            #expect(s.waitForRequests(1))
        }
    }

    @Test func testPermissionRequestSilentServerBoundedByMaxWait() throws {
        try withServer(.silent) { s, dir in
            let r = try hook(dir, "PermissionRequest", stdin: Self.permPayload, extra: ["LEDGE_HOOK_MAX_WAIT": "0.3"])
            #expect(r.stdout.isEmpty)
            #expect(r.elapsed >= 0.3 && r.elapsed < 0.3 + promptExit, "elapsed \(r.elapsed)")
            #expect(s.waitForRequests(1))
            #expect(s.requests.count == 1)
        }
    }

    @Test func testEOFMidWaitExitsZeroEmpty() throws {
        try withServer(.closeAfterRequest) { s, dir in
            let r = try hook(dir, "PermissionRequest", stdin: Self.permPayload, extra: ["LEDGE_HOOK_MAX_WAIT": "5"])
            #expect(r.stdout.isEmpty)
            #expect(r.elapsed < promptExit, "elapsed \(r.elapsed)")
            #expect(s.waitForRequests(1))
            #expect(s.requests.count == 1)
        }
    }

    @Test func testInvalidJSONStdinSendsNothing() throws {
        try withServer(.reply204) { s, dir in
            for bad in ["not json", "", "  ", "{\"a\":1", "[1,2]"] {
                let r = try hook(dir, "Stop", stdin: Data(bad.utf8))
                #expect(r.stdout.isEmpty)
            }
            let r = try hook(dir, "PermissionRequest", stdin: Data("nope".utf8))
            #expect(r.stdout.isEmpty)
            usleep(50_000)
            #expect(s.requests.isEmpty)
        }
    }

    @Test func testStdinOver4MiBSendsNothingExitsZero() throws {
        try withServer(.reply204) { s, dir in
            var big = Data(#"{"k":""#.utf8)
            big.append(Data(repeating: UInt8(ascii: "a"), count: 4 * 1024 * 1024 + 16))
            big.append(Data(#""}"#.utf8))
            let r = try hook(dir, "Stop", stdin: big)
            #expect(r.stdout.isEmpty)
            usleep(50_000)
            #expect(s.requests.isEmpty)
        }
    }

    @Test func testStdinTTYDoesNotBlock() throws {
        try withServer(.reply204) { _, dir in
            let master = posix_openpt(O_RDWR | O_NOCTTY)
            #expect(master >= 0)
            defer { close(master) }
            grantpt(master); unlockpt(master)
            let slave = open(String(cString: ptsname(master)), O_RDWR | O_NOCTTY)
            #expect(slave >= 0)
            let handle = FileHandle(fileDescriptor: slave, closeOnDealloc: true)
            let r2 = try ShimProcess.run("ledge-hook", args: ["Stop"], env: ShimProcess.env(home: dir), stdinHandle: handle)
            #expect(r2.status == 0)
            #expect(r2.stdout.isEmpty)
            #expect(r2.stderr.isEmpty)
            #expect(r2.elapsed < promptExit, "elapsed \(r2.elapsed)")
        }
    }

    // MARK: outputs (byte-exact)

    @Test func testAllowOutputIsByteExact() throws {
        try withServer(.reply(status: 200, body: #"{"decision":"allow"}"#, delay: 0)) { _, dir in
            let r = try hook(dir, "PermissionRequest", stdin: Self.permPayload)
            #expect(r.stdout == Data(Self.allowJSON.utf8))
        }
    }

    @Test func testDenyOutputSplicesMessageVerbatim() throws {
        let serverBody = #"{"decision":"deny","message":"He said \"no\" \\ ü 😀"}"#
        try withServer(.reply(status: 200, body: serverBody, delay: 0)) { _, dir in
            let r = try hook(dir, "PermissionRequest", stdin: Self.permPayload)
            let expected = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"He said \"no\" \\ ü 😀"}}}"#
            #expect(String(decoding: r.stdout, as: UTF8.self) == expected)
            let parsed = try JSONSerialization.jsonObject(with: r.stdout) as? [String: Any]
            let decision = ((parsed?["hookSpecificOutput"] as? [String: Any])?["decision"]) as? [String: Any]
            #expect(decision?["behavior"] as? String == "deny")
            #expect(decision?["message"] as? String == "He said \"no\" \\ ü 😀")
        }
    }

    @Test func testDenyWithoutMessageUsesDefault() throws {
        try withServer(.reply(status: 200, body: #"{"decision":"deny"}"#, delay: 0)) { _, dir in
            let r = try hook(dir, "PermissionRequest", stdin: Self.permPayload)
            #expect(String(decoding: r.stdout, as: UTF8.self)
                    == #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied from Ledge"}}}"#)
        }
    }

    @Test func testNoneAndErrorStatusPrintNothing() throws {
        try withServer(.reply(status: 200, body: #"{"decision":"none"}"#, delay: 0)) { _, dir in
            let out = try hook(dir, "PermissionRequest", stdin: Self.permPayload).stdout; #expect(out.isEmpty)
        }
        try withServer(.reply(status: 500, body: #"{"decision":"allow"}"#, delay: 0)) { _, dir in
            let out = try hook(dir, "PermissionRequest", stdin: Self.permPayload).stdout; #expect(out.isEmpty)
        }
    }

    @Test func testNonPermissionRequestNeverPrintsEvenWithBody() throws {
        try withServer(.reply(status: 200, body: #"{"decision":"allow"}"#, delay: 0)) { _, dir in
            let out = try hook(dir, "Stop", stdin: Self.stopPayload).stdout; #expect(out.isEmpty)
        }
    }

    // MARK: wire format

    @Test func testWireRequestIsHookIngest() throws {
        try withServer(.reply204) { s, dir in
            let r = try hook(dir, "Stop", stdin: Self.stopPayload, extra: ["TERM_PROGRAM": "Apple_Terminal", "TMUX": "/tmp/tmux-501/default,1,0"])
            #expect(r.stdout.isEmpty)
            #expect(s.waitForRequests(1))
            let req = try #require(s.requests.first)
            #expect(req.path == "/ingest/hook")
            let ingest = try JSONDecoder().decode(HookIngest.self, from: req.body)
            #expect(ingest.event == "Stop")
            #expect(ingest.sessionId == "x")
            #expect(ingest.termProgram == "Apple_Terminal")
            #expect(ingest.tmux == true)
            #expect(ingest.ts > 1_700_000_000_000_000_000)
        }
    }
}

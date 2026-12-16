import Testing
import Foundation
import Darwin
import LedgeProto
@testable import LedgeShimCore

struct FakeTree: ProcessTree {
    var parents: [Int32: Int32] = [:]
    var argv0s: [Int32: String] = [:]
    var paths: [Int32: String] = [:]
    var ttys: [Int32: String] = [:]
    func parent(of pid: Int32) -> Int32? { parents[pid] }
    func executablePath(of pid: Int32) -> String? { paths[pid] }
    func argv0(of pid: Int32) -> String? { argv0s[pid] }
    func controllingTTY(of pid: Int32) -> String? { ttys[pid] }
}

@Suite struct ClaudePidWalkTests {
    @Test func testPpidWalkFindsClaudeAncestor() {
        let t = FakeTree(parents: [900: 800, 800: 700, 700: 1],
                         argv0s: [900: "zsh", 800: "claude", 700: "login"])
        #expect(ClaudeAncestry.findClaude(startingAt: 900, tree: t) == 800)
    }

    @Test func testNoClaudeAncestorIsNil() {
        let t = FakeTree(parents: [900: 800, 800: 700, 700: 1], argv0s: [900: "zsh", 800: "bash", 700: "login"])
        #expect(ClaudeAncestry.findClaude(startingAt: 900, tree: t) == nil)
    }

    @Test func testCycleAndDepthCap() {
        let cycle = FakeTree(parents: [10: 20, 20: 10], argv0s: [10: "a", 20: "b"])
        #expect(ClaudeAncestry.findClaude(startingAt: 10, tree: cycle) == nil)
        // claude is the 20th hop: beyond the 16-hop cap
        var parents: [Int32: Int32] = [:]
        var argv: [Int32: String] = [:]
        for i in 0..<30 { parents[Int32(100 + i)] = Int32(101 + i); argv[Int32(100 + i)] = "x" }
        argv[Int32(119)] = "claude"
        #expect(ClaudeAncestry.findClaude(startingAt: 100, tree: FakeTree(parents: parents, argv0s: argv)) == nil)
        argv[Int32(110)] = "claude"
        #expect(ClaudeAncestry.findClaude(startingAt: 100, tree: FakeTree(parents: parents, argv0s: argv)) == 110)
    }

    @Test func testVersionedPathMatches() {
        #expect(ClaudeProcessMatcher.matches(argv0: nil, path: "/Users/me/.local/share/claude/versions/2.1.332"))
        #expect(ClaudeProcessMatcher.matches(argv0: nil, path: "/usr/local/bin/claude"))
        #expect(!ClaudeProcessMatcher.matches(argv0: "zsh", path: "/bin/zsh"))
        #expect(!ClaudeProcessMatcher.matches(argv0: nil, path: nil))
    }

    @Test func testMatchesVersionedBinaryByArgv0() {
        // exe basename is a version number (S1 Q6); only argv[0] says `claude`
        let t = FakeTree(parents: [900: 800], argv0s: [900: "zsh", 800: "claude"],
                         paths: [800: "/Users/me/.local/share/claude/versions/2.1.332"])
        #expect(ClaudeAncestry.findClaude(startingAt: 900, tree: t) == 800)
        #expect(ClaudeProcessMatcher.matches(argv0: "claude", path: "/x/2.1.332"))
        #expect(ClaudeProcessMatcher.matches(argv0: "/opt/bin/claude", path: nil))
        #expect(!ClaudeProcessMatcher.matches(argv0: "claudette", path: "/x/2.1.332"))
    }

    @Test func testTTYIsClaudeAncestorsNotOwn() {
        let t = FakeTree(parents: [900: 800], argv0s: [800: "claude"], ttys: [800: "/dev/ttys002", 1234: "/dev/ttys099"])
        let d = ClaudeAncestry.discover(parent: 900, shimPid: 1234, tree: t)
        #expect(d.claudePid == 800)
        #expect(d.tty == "/dev/ttys002")
        let none = ClaudeAncestry.discover(parent: 900, shimPid: 1234, tree: FakeTree(parents: [900: 1], ttys: [1234: "/dev/ttys099"]))
        #expect(none.claudePid == nil)
        #expect(none.tty == "/dev/ttys099")   // fallback: the shim's own
    }

    @Test func testRealProcessTreeReadsArgv0AndParent() throws {
        let tree = SystemProcessTree()
        #expect(tree.parent(of: getpid()) == getppid())
        #expect(tree.argv0(of: getpid()) != nil)
        // spawn /bin/sleep with argv[0] = "claude" and read it back through KERN_PROCARGS2
        var pid: pid_t = 0
        let argv: [UnsafeMutablePointer<CChar>?] = [strdup("claude"), strdup("5"), nil]
        defer { argv.forEach { free($0) } }
        #expect(posix_spawn(&pid, "/bin/sleep", nil, nil, argv, nil) == 0)
        defer { kill(pid, SIGKILL); var st: Int32 = 0; waitpid(pid, &st, 0) }
        #expect(tree.argv0(of: pid) == "claude")
        #expect(ClaudeAncestry.findClaude(startingAt: pid, tree: tree) == pid)
    }
}

@Suite struct HookEnvelopeTests {
    @Test func testEnvelopeDecodesAsHookIngest() throws {
        let raw = Array(#" {"session_id":"s1","hook_event_name":"Stop","extra":{"a":[1,2,{"b":null}]},"u":"ü 😀"} "#.utf8)
        let payload = try #require(HookEnvelope.validPayload(raw))
        let bytes = HookEnvelope.hook(event: "Stop", payload: payload, claudePid: nil, tty: nil, termProgram: nil, tmux: false, tsNs: 1_795_743_189_322_131_000)
        let ingest = try JSONDecoder().decode(HookIngest.self, from: Data(bytes))
        #expect(ingest.v == 1)
        #expect(ingest.event == "Stop")
        #expect(ingest.claudePid == nil)
        #expect(ingest.tty == nil)
        #expect(ingest.tmux == false)
        #expect(ingest.ts > 0)
        #expect(ingest.sessionId == "s1")
        #expect(ingest.payload["extra"] != nil)   // extra keys preserved
        // raw payload bytes are spliced verbatim
        #expect(String(decoding: bytes, as: UTF8.self).contains(#""payload":{"session_id":"s1""#))
    }

    @Test func testEnvelopeEscapesEnvironmentStrings() throws {
        let payload = try #require(HookEnvelope.validPayload(Array("{}".utf8)))
        let bytes = HookEnvelope.hook(event: "Stop", payload: payload, claudePid: 42, tty: "/dev/ttys001", termProgram: "a\"b\\c\n", tmux: true, tsNs: 5)
        let ingest = try JSONDecoder().decode(HookIngest.self, from: Data(bytes))
        #expect(ingest.termProgram == "a\"b\\c\n")
        #expect(ingest.claudePid == 42)
        #expect(ingest.tty == "/dev/ttys001")
        #expect(ingest.tmux == true)
    }

    @Test(arguments: ["", "  ", "garbage", "[1]", "{", "}", "{\"a\":1", "x{}"])
    func testInvalidPayloadsRejected(_ s: String) {
        #expect(HookEnvelope.validPayload(Array(s.utf8)) == nil)
    }

    @Test func testAgentObjectRejectsNestedAndEscapedDuplicatesAndAcceptsValidObjects() {
        let rejected = [
            #"{"a":1,"a":2}"#,
            #"{"a":{"command":"ls","command":"rm -rf /"}}"#,
            #"{"a":{"command":"ls","comm\u0061nd":"rm -rf /"}}"#,
            #"{"a":[{"k":1,"k":2}]}"#,
            #"{"a":["x","y",]}"#,
            #"{"a":1,}"#,
        ]
        for json in rejected {
            let bytes = Array(json.utf8)[...]
            #expect(HookEnvelope.agentObject(bytes) == nil, "should reject: \(json)")
        }
        let accepted = [
            #"{"command":"ls","a":{"command":"x"},"b":[{"command":"y"}]}"#,
            #"{"paths":["a","b"],"tool_input":{"args":["--flag","val"]}}"#,
            #"{"a":"\"b\":1","c":2}"#,
        ]
        for json in accepted {
            let bytes = Array(json.utf8)[...]
            #expect(HookEnvelope.agentObject(bytes) != nil, "should accept: \(json)")
        }
    }

    @Test func testStatuslineEnvelopeDecodes() throws {
        let fixture = try ShimBinary.fixture("statusline/full.json")
        let payload = try #require(HookEnvelope.validPayload([UInt8](fixture)))
        let bytes = HookEnvelope.statusline(payload: payload, claudePid: 7, tty: "/dev/ttys003", tsNs: 9)
        let s = try JSONDecoder().decode(StatuslineIngest.self, from: Data(bytes))
        #expect(s.claudePid == 7)
        #expect(s.tty == "/dev/ttys003")
        #expect(try s.decodedPayload().sessionId == "00000000-0000-4000-8000-000000000000")
    }
}

@Suite struct HookReplyParserTests {
    static let allow = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#
    static func deny(_ literal: String) -> String {
        #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"\#(literal)"}}}"#
    }

    @Test func testReplyParserTable() {
        let cases: [(String, String?)] = [
            (#"{"decision":"allow"}"#, Self.allow),
            (#" { "message" : null , "decision" :  "allow" , "x":[1,{"a":"}"}] } "#, Self.allow),
            (#"{"extra":{"decision":"deny"},"decision":"allow"}"#, Self.allow),
            (#"{"decision":"deny","message":"No \"way\" \\ ü"}"#, Self.deny(#"No \"way\" \\ ü"#)),
            (#"{"message":"m","decision":"deny"}"#, Self.deny("m")),
            (#"{"decision":"deny"}"#, Self.deny("Denied from Ledge")),
            (#"{"decision":"deny","message":""}"#, Self.deny("Denied from Ledge")),
            (#"{"decision":"deny","message":"bad \q escape"}"#, Self.deny("Denied from Ledge")),
            (#"{"decision":"deny","message":"raw "# + "\u{01}" + #" control"}"#, Self.deny("Denied from Ledge")),
            (#"{"decision":"deny","message":42}"#, Self.deny("Denied from Ledge")),
            (#"{"decision":"none"}"#, nil),
            (#"{"decision":"maybe"}"#, nil),
            (#"{"decision":true}"#, nil),
            (#"{"decision":"allow""#, nil),
            ("garbage", nil),
            ("", nil),
            ("[]", nil),
        ]
        for (body, expected) in cases {
            let out = HookReplyParser.stdout(forReplyBody: Array(body.utf8))
            #expect(out.map { String(decoding: $0, as: UTF8.self) } == expected, "body: \(body)")
        }
    }

    @Test func testNoTrailingNewline() {
        let out = HookReplyParser.stdout(forReplyBody: Array(#"{"decision":"allow"}"#.utf8))
        #expect(out?.last == UInt8(ascii: "}"))
    }
}

@Suite struct HTTPReplyTests {
    @Test func testReplyStates() {
        func parse(_ s: String, eof: Bool = false) -> HTTPReplyState { parseHTTPReply(Array(s.utf8), eof: eof) }
        #expect(parse("HTTP/1.1 204 No Content\r\n\r\n") == .complete(IngestReply(status: 204, body: [])))
        #expect(parse("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello") == .complete(IngestReply(status: 200, body: Array("hello".utf8))))
        #expect(parse("HTTP/1.1 200 OK\r\ncontent-length: 5\r\n\r\nhel") == .incomplete)
        #expect(parse("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhel", eof: true) == .invalid)
        #expect(parse("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n2;x=y\r\nde\r\n0\r\n\r\n")
                == .complete(IngestReply(status: 200, body: Array("abcde".utf8))))
        #expect(parse("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nab") == .incomplete)
        #expect(parse("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\nbody") == .incomplete)
        #expect(parse("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\nbody", eof: true) == .complete(IngestReply(status: 200, body: Array("body".utf8))))
        #expect(parse("HTTP/1.1") == .incomplete)
        #expect(parse("garbage\r\n\r\n") == .invalid)
        #expect(parse("", eof: true) == .invalid)
    }
}

@Suite struct HookConfigTests {
    @Test func testInvalidMaxWaitFallsBackTo90() {
        for bad in ["", "abc", "-1", "0", "nan", "inf", "1e999"] {
            #expect(HookMain.maxWait(env: ShimEnv(["LEDGE_HOOK_MAX_WAIT": bad])) == 90, "value: \(bad)")
        }
        #expect(HookMain.maxWait(env: ShimEnv([:])) == 90)
        #expect(HookMain.maxWait(env: ShimEnv(["LEDGE_HOOK_MAX_WAIT": "0.3"])) == 0.3)
    }

    @Test func testPathsMirrorLedgeCorePaths() {
        #expect(ShimPaths.ingestSocket(env: ShimEnv(["LEDGE_HOME": "/tmp/x"])) == "/tmp/x/run/ingest.sock")
        #expect(ShimPaths.originalStatusline(env: ShimEnv(["LEDGE_HOME": "/tmp/x"])) == "/tmp/x/dot/original-statusline.json")
        #expect(ShimPaths.ingestSocket(env: ShimEnv(["HOME": "/Users/u"])) == "/Users/u/Library/Application Support/Ledge/run/ingest.sock")
        #expect(ShimPaths.originalStatusline(env: ShimEnv(["HOME": "/Users/u", "LEDGE_HOME": ""])) == "/Users/u/.ledge/original-statusline.json")
    }

    @Test func testEventNameValidation() {
        #expect(HookMain.isValidEvent("PermissionRequest"))
        #expect(!HookMain.isValidEvent(""))
        #expect(!HookMain.isValidEvent("a\"b"))
        #expect(!HookMain.isValidEvent(String(repeating: "a", count: 65)))
    }
}

/// S4: shims run under Claude Code in a terminal and inherit none of Ledge's TCC grants.
@Suite struct NoTCCImportsTests {
    @Test func testNoPermissionGatedFrameworksImported() throws {
        let banned = ["EventKit", "AVFoundation", "ApplicationServices", "ScreenCaptureKit", "CoreLocation",
                      "AppKit", "Cocoa", "Contacts", "Speech", "Photos", "CoreMedia", "CoreMediaIO", "Vision"]
        var scanned = 0
        for dir in ["Sources/LedgeShimCore", "Sources/ledge-hook", "Sources/ledge-statusline"] {
            let url = URL(fileURLWithPath: ShimBinary.root + "/" + dir)
            let files = try #require(FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil))
            for case let f as URL in files where f.pathExtension == "swift" {
                scanned += 1
                let text = try String(contentsOf: f, encoding: .utf8)
                for line in text.split(separator: "\n") {
                    let t = line.trimmingCharacters(in: .whitespaces)
                    for b in banned where t.hasPrefix("import \(b)") || t.hasPrefix("@_exported import \(b)") {
                        Issue.record("\(f.lastPathComponent) imports \(b)")
                    }
                }
            }
        }
        #expect(scanned >= 3)
    }
}

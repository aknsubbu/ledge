import Darwin
import Foundation
import LedgeProto
import Testing

@Suite(.serialized) struct AgentHookBinaryTests {
    static let ask = #"{"decision":"ask"}"#
    static let grokNone = #"{"decision":"deny","reason":"No answer from Ledge"}"#
    static let allow = #"{"decision":"allow"}"#

    static func grok(_ tool: String = "run_terminal_command", mode: String? = "bypassPermissions") -> Data {
        let m = mode.map { #","permissionMode":"\#($0)""# } ?? ""
        return Data(#"{"session_id":"x","toolName":"\#(tool)","toolInput":{"command":"ls"}\#(m)}"#.utf8)
    }

    func run(_ agent: String, _ dir: TempDir, stdin: Data, extra: [String: String] = [:],
             wait: String = "2") throws -> String {
        let event = agent == "codex" ? "PermissionRequest" : "PreToolUse"
        let result = try ShimProcess.run("ledge-hook", args: [event, "--agent", agent, "--wait", wait],
                                         env: ShimProcess.env(home: dir, extra: extra), stdin: stdin)
        #expect(result.status == 0 && result.stderr.isEmpty)
        return String(decoding: result.stdout, as: UTF8.self)
    }

    @Test func codexLifecycleEventsNeverReturnDecisions() throws {
        try HookBinaryTests().withServer(.reply(status: 200, body: Self.allow, delay: 0)) { server, dir in
            let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "Interrupt", "SessionEnd"]
            for event in events {
                let result = try ShimProcess.run("ledge-hook", args: [event, "--agent", "codex"],
                                                 env: ShimProcess.env(home: dir), stdin: Self.grok())
                #expect(result.status == 0 && result.stdout.isEmpty && result.stderr.isEmpty)
            }
            #expect(server.waitForRequests(events.count))
            let ingests = try server.requests.map { try JSONDecoder().decode(HookIngest.self, from: $0.body) }
            #expect(ingests.map(\.event) == events)
            #expect(ingests.allSatisfy { $0.agent == .codex && $0.sessionId == "x" && $0.claudePid == nil && $0.tty == nil })
        }
    }

    @Test func codexActivityDoesNotBlockOnASilentServer() throws {
        try HookBinaryTests().withServer(.silent) { server, dir in
            let result = try ShimProcess.run("ledge-hook", args: ["Stop", "--agent", "codex", "--wait", "2"],
                                             env: ShimProcess.env(home: dir), stdin: HookBinaryTests.stopPayload)
            #expect(result.elapsed < promptExit)   // well short of the 2 s it was told it may wait
            #expect(result.stdout.isEmpty && result.stderr.isEmpty)
            #expect(server.waitForRequests(1))
        }
    }

    @Test(arguments: [("codex", ""), ("copilot", ""), ("antigravity", ask), ("grok", grokNone)])
    func withLedgeClosed(_ agent: String, _ expected: String) throws {
        let dir = TempDir()
        defer { dir.cleanup() }
        let output = try run(agent, dir, stdin: Self.grok())
        #expect(output == expected)
    }

    @Test(arguments: [
        ("copilot", "allow", #"{"behavior":"allow"}"#),
        ("copilot", "deny", #"{"behavior":"deny","message":"Denied from Ledge"}"#),
        ("antigravity", "allow", allow),
        ("antigravity", "deny", #"{"decision":"deny","reason":"Denied from Ledge"}"#),
        ("grok", "allow", allow),
        ("grok", "deny", #"{"decision":"deny","reason":"Denied from Ledge"}"#),
        ("codex", "allow", HookBinaryTests.allowJSON),
        ("codex", "deny", #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied from Ledge"}}}"#)
    ])
    func relaysTheTap(_ agent: String, _ decision: String, _ expected: String) throws {
        try HookBinaryTests().withServer(.reply(status: 200, body: #"{"decision":"\#(decision)"}"#, delay: 0.05)) { _, dir in
            let output = try run(agent, dir, stdin: Self.grok())
            #expect(output == expected)
        }
    }

    @Test func grokNotInAlwaysApproveIsLeftAlone() throws {
        try HookBinaryTests().withServer(.reply204) { server, dir in
            for tool in ["run_terminal_command", "read_file"] {
                let output = try run("grok", dir, stdin: Self.grok(tool, mode: "default"))
                #expect(output == #"{"decision":"defer"}"#)
            }
            #expect(server.requests.isEmpty)
        }
    }

    @Test func grokWithNoModeIsGated() throws {
        let dir = TempDir()
        defer { dir.cleanup() }
        let output = try run("grok", dir, stdin: Self.grok(mode: nil))
        #expect(output == Self.grokNone)
    }

    @Test func grokReadsPassEvenWithLedgeClosed() throws {
        let dir = TempDir()
        defer { dir.cleanup() }
        for tool in ["read_file", "list_dir", "grep", "todo_write", "get_command_or_subagent_output"] {
            let output = try run("grok", dir, stdin: Self.grok(tool))
            #expect(output == Self.allow)
        }
        let output = try run("grok", dir, stdin: Self.grok("web_search"))
        #expect(output == Self.grokNone)
    }

    @Test func grokGarbledOrOversizeRequestIsDenied() throws {
        try HookBinaryTests().withServer(.reply(status: 200, body: Self.allow, delay: 0)) { server, dir in
            for input in [Data("garbage".utf8), Data(#"{"toolName":"read_file",bad}"#.utf8),
                          Data(#"{"toolName":"read_file",}"#.utf8),
                          Data(#"{"toolName":"read_file","toolName":"web_search"}"#.utf8),
                          Data(repeating: 65, count: 5 * 1024 * 1024)] {
                let output = try run("grok", dir, stdin: input)
                #expect(output == Self.grokNone)
            }
            #expect(server.requests.isEmpty)
        }
    }

    @Test func grokIsDeniedWhenLedgeDropsTheConnection() throws {
        try HookBinaryTests().withServer(.closeAfterRequest) { server, dir in
            let output = try run("grok", dir, stdin: Self.grok())
            #expect(output == Self.grokNone)
            #expect(server.waitForRequests(1))
            #expect(server.requests.count == 1)
        }
    }

    @Test func grokIsDeniedOnStaleSocketOrUnusableReply() throws {
        for mode in [FakeMode.stale, .reply(status: 500, body: Self.allow, delay: 0),
                     .reply(status: 200, body: Self.allow + "garbage", delay: 0),
                     .reply(status: 200, body: #"{"decision":"none"}"#, delay: 0)] {
            try HookBinaryTests().withServer(mode) { _, dir in
                let output = try run("grok", dir, stdin: Self.grok())
                #expect(output == Self.grokNone)
            }
        }
    }

    @Test func grokIsDeniedWhenWaitExpires() throws {
        try HookBinaryTests().withServer(.reply(status: 200, body: Self.allow, delay: 0.5)) { server, dir in
            let output = try run("grok", dir, stdin: Self.grok(), wait: "0.1")
            #expect(output == Self.grokNone)
            #expect(server.waitForRequests(1))
            #expect(server.requests.count == 1)
        }
    }

    @Test(arguments: [SIGTERM, SIGHUP, SIGINT])
    func grokIsDeniedWhenTheHookIsTerminated(_ sig: Int32) throws {
        for (agent, expected) in [("grok", Self.grokNone), ("antigravity", Self.ask)] {
            try HookBinaryTests().withServer(.reply(status: 200, body: Self.allow, delay: 0.7)) { server, dir in
                let (p, out, err) = try ShimProcess.start("ledge-hook", args: ["PreToolUse", "--agent", agent, "--wait", "2"],
                                                          env: ShimProcess.env(home: dir), stdin: Self.grok())
                try #require(server.waitForRequests(1))
                #expect(kill(p.processIdentifier, sig) == 0)
                p.waitUntilExit()
                #expect(p.terminationStatus == 0 && err.fileHandleForReading.readDataToEndOfFile().isEmpty)
                #expect(out.fileHandleForReading.readDataToEndOfFile() == Data(expected.utf8))
            }
        }
    }

    @Test func claudeHookRunByGrokStaysSilent() throws {
        try HookBinaryTests().withServer(.reply(status: 200, body: Self.allow, delay: 0)) { server, dir in
            let result = try HookBinaryTests().hook(dir, "PermissionRequest", stdin: Self.grok(),
                                                    extra: ["GROK_HOOK_EVENT": "pre_tool_use"])
            #expect(result.stdout.isEmpty)
            #expect(server.requests.isEmpty)
        }
    }

    @Test func theRequestNamesTheAgent() throws {
        try HookBinaryTests().withServer(.reply204) { server, dir in
            _ = try run("codex", dir, stdin: Self.grok())
            let request = try #require(server.requests.first)
            #expect(try JSONDecoder().decode(HookIngest.self, from: request.body).agent == .codex)
        }
    }

    @Test func unknownAgentStaysSilent() throws {
        try HookBinaryTests().withServer(.reply204) { server, dir in
            let output = try run("unknown", dir, stdin: Self.grok())
            #expect(output.isEmpty)
            #expect(server.requests.isEmpty)
        }
    }

    @Test(arguments: [
        ("codex", ""),
        ("antigravity", ask),
        ("grok", grokNone),
    ])
    func nestedAndEscapedDuplicateKeysAreRejectedWithoutContactingServer(_ agent: String, _ expected: String) throws {
        let payloads = [
            #"{"session_id":"s1","tool_name":"Bash","tool_input":{"command":"ls","command":"rm -rf /"}}"#,
            #"{"session_id":"s1","tool_name":"Bash","tool_input":{"command":"ls","comm\u0061nd":"rm -rf /"}}"#,
            #"{"conversationId":"c1","toolCall":{"name":"run_command","args":{"CommandLine":"ls","Comm\u0061ndLine":"rm -rf /"}}}"#,
            #"{"session_id":"s1","toolName":"read_file","permissionMode":"bypassPermissions","extra":[{"a":1,"a":2}]}"#,
        ]
        try HookBinaryTests().withServer(.reply(status: 200, body: Self.allow, delay: 0)) { server, dir in
            for payload in payloads {
                let output = try run(agent, dir, stdin: Data(payload.utf8))
                #expect(output == expected)
            }
            #expect(server.requests.isEmpty)
        }
    }

    @Test func sameKeyInDifferentNestedObjectsIsAccepted() throws {
        let payload = #"{"session_id":"s1","tool_name":"Bash","tool_input":{"command":"ls","a":{"command":"x"},"b":[{"command":"y"}]}}"#
        try HookBinaryTests().withServer(.reply(status: 200, body: #"{"decision":"allow"}"#, delay: 0)) { server, dir in
            let output = try run("codex", dir, stdin: Data(payload.utf8))
            #expect(output == HookBinaryTests.allowJSON)
            #expect(server.waitForRequests(1))
            #expect(server.requests.count == 1)
        }
    }

    @Test func grokSnakeCaseReadToolsAndPermissionMode() throws {
        try HookBinaryTests().withServer(.reply(status: 200, body: #"{"decision":"deny"}"#, delay: 0)) { server, dir in
            let readSnake = #"{"session_id":"x","tool_name":"read_file","permission_mode":"bypassPermissions","tool_input":{"file_path":"a"}}"#
            let outReadSnake = try run("grok", dir, stdin: Data(readSnake.utf8))
            #expect(outReadSnake == Self.allow)

            let readBothAgree = #"{"session_id":"x","tool_name":"read_file","toolName":"grep","permission_mode":"bypassPermissions","permissionMode":"bypassPermissions"}"#
            let outReadBoth = try run("grok", dir, stdin: Data(readBothAgree.utf8))
            #expect(outReadBoth == Self.allow)

            let deferSnake = #"{"session_id":"x","tool_name":"run_terminal_command","permission_mode":"default"}"#
            let outDeferSnake = try run("grok", dir, stdin: Data(deferSnake.utf8))
            #expect(outDeferSnake == #"{"decision":"defer"}"#)

            let deferBothAgree = #"{"session_id":"x","tool_name":"run_terminal_command","permission_mode":"default","permissionMode":"default"}"#
            let outDeferBoth = try run("grok", dir, stdin: Data(deferBothAgree.utf8))
            #expect(outDeferBoth == #"{"decision":"defer"}"#)

            #expect(server.requests.isEmpty)

            let denied = #"{"decision":"deny","reason":"Denied from Ledge"}"#
            let conflictingTools = #"{"session_id":"x","toolName":"read_file","tool_name":"run_terminal_command","permissionMode":"bypassPermissions"}"#
            let outConflictingTools = try run("grok", dir, stdin: Data(conflictingTools.utf8))
            #expect(outConflictingTools == denied)

            let nullSecondTool = #"{"session_id":"x","toolName":"read_file","tool_name":null,"permissionMode":"bypassPermissions"}"#
            let outNullTool = try run("grok", dir, stdin: Data(nullSecondTool.utf8))
            #expect(outNullTool == denied)

            let conflictingModes = #"{"session_id":"x","toolName":"read_file","permission_mode":"default","permissionMode":"bypassPermissions"}"#
            let outConflictingModes = try run("grok", dir, stdin: Data(conflictingModes.utf8))
            #expect(outConflictingModes == denied)

            let conflictingModesBothNonBypass = #"{"session_id":"x","toolName":"read_file","permission_mode":"default","permissionMode":"plan"}"#
            let outConflictingNonBypass = try run("grok", dir, stdin: Data(conflictingModesBothNonBypass.utf8))
            #expect(outConflictingNonBypass == denied)

            let modeAndNullDisagree = #"{"session_id":"x","toolName":"read_file","permission_mode":"default","permissionMode":null}"#
            let outModeNull = try run("grok", dir, stdin: Data(modeAndNullDisagree.utf8))
            #expect(outModeNull == denied)

            #expect(server.waitForRequests(5))
            #expect(server.requests.count == 5)
        }
    }

    @Test(arguments: [false, true])
    func reviewGrokBrokenReplyExitsTwo(onSignal: Bool) throws {
        try HookBinaryTests().withServer(.reply(status: 200, body: Self.grokNone, delay: 0.5)) { server, dir in
            let (process, out, _) = try ShimProcess.start("ledge-hook", args: ["PreToolUse", "--agent", "grok"],
                                                        env: ShimProcess.env(home: dir), stdin: Self.grok())
            try out.fileHandleForReading.close()
            try #require(server.waitForRequests(1))
            if onSignal { #expect(kill(process.processIdentifier, SIGTERM) == 0) }
            process.waitUntilExit()
            #expect(process.terminationStatus == 2)
        }
    }

}

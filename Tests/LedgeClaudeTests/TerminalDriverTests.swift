import Foundation
import Testing
import LedgeCore
@testable import LedgeClaude

@Suite struct TerminalAppDriverTests {
    @Test func testInjectScriptGolden() throws {
        let script = try TerminalAppDriver.injectScript(tty: "/dev/ttys003", text: #"say "hi" \ ü 😀"#)
        let expected = """
        tell application "Terminal"
        \tset matches to {}
        \trepeat with w in windows
        \t\trepeat with t in tabs of w
        \t\t\tif (tty of t) is "/dev/ttys003" then set end of matches to t
        \t\tend repeat
        \tend repeat
        \tif (count of matches) is not 1 then return "ERR:" & (count of matches)
        \tdo script "say \\"hi\\" \\\\ ü 😀" in item 1 of matches
        \treturn "OK"
        end tell
        """
        #expect(script == expected)
    }

    @Test func testSubmitSendsTextThenSeparateEnter() async throws {
        let scripts = FakeScriptRunner()
        let clock = ManualClock()
        let driver = TerminalAppDriver(scripts: scripts, clock: clock)

        try await driveClock(clock, step: .milliseconds(500)) {
            try await driver.inject(tty: "/dev/ttys003", text: "hello world")
        }

        #expect(scripts.scripts.count == 2)
        #expect(scripts.scripts[0].contains(#"do script "hello world" in item 1 of matches"#))
        #expect(scripts.scripts[1].contains(#"do script "" in item 1 of matches"#))
    }

    @Test func testInterruptIsCtrlC() async throws {
        let scripts = FakeScriptRunner()
        let driver = TerminalAppDriver(scripts: scripts)

        try await driver.sendInterrupt(tty: "/dev/ttys003")

        let expected = """
        tell application "Terminal"
        \tset matches to {}
        \trepeat with w in windows
        \t\trepeat with t in tabs of w
        \t\t\tif (tty of t) is "/dev/ttys003" then set end of matches to t
        \t\tend repeat
        \tend repeat
        \tif (count of matches) is not 1 then return "ERR:" & (count of matches)
        \tdo script (ASCII character 3) in item 1 of matches
        \treturn "OK"
        end tell
        """
        #expect(scripts.scripts == [expected])
        #expect(!scripts.scripts[0].contains("ASCII character 27"))
    }

    @Test func testFocusScriptGolden() throws {
        let script = try TerminalAppDriver.focusScript(tty: "/dev/ttys003")
        let expected = """
        tell application "Terminal"
        \tset matches to {}
        \tset matchWins to {}
        \trepeat with w in windows
        \t\trepeat with t in tabs of w
        \t\t\tif (tty of t) is "/dev/ttys003" then
        \t\t\t\tset end of matches to t
        \t\t\t\tset end of matchWins to w
        \t\t\tend if
        \t\tend repeat
        \tend repeat
        \tif (count of matches) is not 1 then return "ERR:" & (count of matches)
        \tset selected of item 1 of matches to true
        \tset index of item 1 of matchWins to 1
        \tactivate
        \treturn "OK"
        end tell
        """
        #expect(script == expected)
    }

    @Test func testOpenDirScriptGolden() throws {
        let script = try TerminalAppDriver.openScript(dir: "/Users/me/My Proj/it's")
        let expected = """
        tell application "Terminal"
        \tdo script "cd '/Users/me/My Proj/it'\\\\''s' && claude"
        \treturn "OK"
        end tell
        """
        #expect(script == expected)
    }

    @Test func testOpenDirRejectsRelativeAndControlChars() async {
        let scripts = FakeScriptRunner()
        let driver = TerminalAppDriver(scripts: scripts)
        await #expect(throws: TerminalError.invalidDirectory) {
            try await driver.open(dir: "relative/path")
        }
        await #expect(throws: TerminalError.invalidDirectory) {
            try await driver.open(dir: "/tmp/bad\ndir")
        }
        #expect(scripts.scripts.isEmpty)
    }

    @Test func testTtyInjectionAttemptRejected() async {
        let scripts = FakeScriptRunner()
        let driver = TerminalAppDriver(scripts: scripts)
        let hostile = #"/dev/ttys1" & (do shell script "x") & ""#
        await #expect(throws: TerminalError.invalidTTY) {
            try await driver.inject(tty: hostile, text: "hi")
        }
        await #expect(throws: TerminalError.invalidTTY) {
            try await driver.sendInterrupt(tty: hostile)
        }
        await #expect(throws: TerminalError.invalidTTY) {
            try await driver.focus(tty: hostile)
        }
        #expect(scripts.scripts.isEmpty)
    }

    @Test func testWrongTtyNoMatchIsUnavailable() async {
        let scripts = FakeScriptRunner { _ in "ERR:0" }
        let driver = TerminalAppDriver(scripts: scripts)
        await #expect(throws: TerminalError.noMatchingTab) {
            try await driver.inject(tty: "/dev/ttys003", text: "hi")
        }
        #expect(scripts.scripts.count == 1)
    }

    @Test func testAmbiguousTabUnavailable() async {
        let scripts = FakeScriptRunner { _ in "ERR:2" }
        let driver = TerminalAppDriver(scripts: scripts)
        await #expect(throws: TerminalError.ambiguousTab(2)) {
            try await driver.inject(tty: "/dev/ttys003", text: "hi")
        }
    }

    @Test func testNeverFallsBackToFrontTab() async throws {
        let scripts = FakeScriptRunner { _ in "ERR:0" }
        let driver = TerminalAppDriver(scripts: scripts)
        await #expect(throws: TerminalError.noMatchingTab) {
            try await driver.inject(tty: "/dev/ttys099", text: "hi")
        }
        let s = try #require(scripts.scripts.first)
        #expect(!s.contains("front window"))
        #expect(!s.contains("selected tab"))
    }

    @Test func returnIsNotSentWhenADialogAppearsAfterTyping() async throws {
        let scripts = FakeScriptRunner()
        let clock = ManualClock()
        let driver = TerminalAppDriver(scripts: scripts, clock: clock)
        let safe = SafeFor(1)
        await #expect(throws: TerminalError.blocked) {
            try await driveClock(clock, step: .milliseconds(500)) {
                try await driver.inject(tty: "/dev/ttys003", text: "hi", stillSafe: { safe.ask() })
            }
        }
        #expect(scripts.scripts.count == 1)
    }

    @Test func iTermTypesNothingWhenADialogIsOpen() async throws {
        let scripts = FakeScriptRunner()
        await #expect(throws: TerminalError.blocked) {
            try await ITermDriver(scripts: scripts).inject(tty: "/dev/ttys003", text: "hi", stillSafe: { false })
        }
        #expect(scripts.scripts.isEmpty)
    }

    @Test func tmuxDoesNotPressEnterWhenBlocked() async throws {
        let runner = FakeTerminalCommandRunner { _, args, _ in
            args.first == "list-panes" ? CommandResult(status: 0, stdout: Data("/dev/ttys005\t%7\n".utf8)) : CommandResult(status: 0)
        }
        let driver = TmuxDriver(commands: runner, tmuxPath: "/opt/homebrew/bin/tmux")
        let safe = SafeFor(1)
        await #expect(throws: TerminalError.blocked) {
            try await driver.inject(tty: "/dev/ttys005", text: "hi", stillSafe: { safe.ask() })
        }
        #expect(!runner.calls.contains { $0.args.last == "Enter" })
    }
}

@Suite struct TmuxDriverTests {
    @Test func testInjectArgvGoldens() async throws {
        let runner = FakeTerminalCommandRunner { _, args, _ in
            if args.first == "list-panes" {
                return CommandResult(status: 0, stdout: Data("/dev/ttys002\t%1\n/dev/ttys005\t%7\n".utf8))
            }
            return CommandResult(status: 0)
        }
        let driver = TmuxDriver(commands: runner, tmuxPath: "/opt/homebrew/bin/tmux")

        try await driver.inject(tty: "/dev/ttys005", text: "run tests")

        #expect(runner.calls.count == 3)
        #expect(runner.calls[0].exe == "/opt/homebrew/bin/tmux")
        #expect(runner.calls[0].args == ["list-panes", "-a", "-F", "#{pane_tty}\t#{pane_id}"])
        #expect(runner.calls[1].args == ["send-keys", "-t", "%7", "-l", "--", "run tests"])
        #expect(runner.calls[2].args == ["send-keys", "-t", "%7", "Enter"])
    }

    @Test func testInterruptArgvGolden() async throws {
        let runner = FakeTerminalCommandRunner { _, args, _ in
            if args.first == "list-panes" {
                return CommandResult(status: 0, stdout: Data("/dev/ttys005\t%7\n".utf8))
            }
            return CommandResult(status: 0)
        }
        let driver = TmuxDriver(commands: runner, tmuxPath: "/opt/homebrew/bin/tmux")

        try await driver.sendInterrupt(tty: "/dev/ttys005")

        #expect(runner.calls.count == 2)
        #expect(runner.calls[1].args == ["send-keys", "-t", "%7", "C-c"])
    }

    @Test func testTwoPanesSameTtyUnavailable() async {
        let runner = FakeTerminalCommandRunner { _, args, _ in
            if args.first == "list-panes" {
                return CommandResult(status: 0, stdout: Data("/dev/ttys005\t%7\n/dev/ttys005\t%8\n".utf8))
            }
            return CommandResult(status: 0)
        }
        let driver = TmuxDriver(commands: runner, tmuxPath: "/opt/homebrew/bin/tmux")
        await #expect(throws: TerminalError.ambiguousTab(2)) {
            try await driver.inject(tty: "/dev/ttys005", text: "hi")
        }
    }

    @Test func testNoMatchingPaneUnavailable() async {
        let runner = FakeTerminalCommandRunner { _, _, _ in
            CommandResult(status: 0, stdout: Data("/dev/ttys001\t%1\n".utf8))
        }
        let driver = TmuxDriver(commands: runner, tmuxPath: "/opt/homebrew/bin/tmux")
        await #expect(throws: TerminalError.noMatchingTab) {
            try await driver.inject(tty: "/dev/ttys005", text: "hi")
        }
    }

    @Test func testTtyInjectionRejected() async {
        let runner = FakeTerminalCommandRunner()
        let driver = TmuxDriver(commands: runner, tmuxPath: "/opt/homebrew/bin/tmux")
        await #expect(throws: TerminalError.invalidTTY) {
            try await driver.inject(tty: "/dev/ttys1;rm -rf /", text: "hi")
        }
        #expect(runner.calls.isEmpty)
    }

    @Test func testFocusAndOpen() async throws {
        let runner = FakeTerminalCommandRunner { _, args, _ in
            if args.first == "list-panes" {
                return CommandResult(status: 0, stdout: Data("/dev/ttys005\t%7\n".utf8))
            }
            return CommandResult(status: 0)
        }
        let driver = TmuxDriver(commands: runner, tmuxPath: "/opt/homebrew/bin/tmux")
        try await driver.focus(tty: "/dev/ttys005")
        #expect(runner.calls[1].args == ["select-window", "-t", "%7"])
        #expect(runner.calls[2].args == ["select-pane", "-t", "%7"])
        await #expect(throws: TerminalError.unsupported) {
            try await driver.open(dir: "/tmp")
        }
    }

    @Test func testMissingTmuxBinaryThrowsUnsupported() async {
        let runner = FakeTerminalCommandRunner()
        let driver = TmuxDriver(commands: runner, isExecutable: { _ in false })
        await #expect(throws: TerminalError.unsupported) {
            try await driver.inject(tty: "/dev/ttys005", text: "hi")
        }
        #expect(runner.calls.isEmpty)
    }
}

@Suite struct TerminalRunnerAndITermTests {
    @Test func testOsascriptRunnerPipesStdinAndMapsAutomationDenied() async throws {
        let commands = FakeTerminalCommandRunner { exe, args, stdin in
            #expect(exe == "/usr/bin/osascript")
            #expect(args == ["-"])
            #expect(stdin == Data("return \"OK\"".utf8))
            return CommandResult(status: 0, stdout: Data("OK\n".utf8))
        }
        let runner = OsascriptRunner(commands: commands)
        #expect(try await runner.run("return \"OK\"") == "OK")

        let denied = OsascriptRunner(commands: FakeTerminalCommandRunner { _, _, _ in
            CommandResult(status: 1, stderr: Data("execution error: Not authorized to send Apple events to Terminal. (-1743)".utf8))
        })
        await #expect(throws: TerminalError.automationDenied) {
            _ = try await denied.run("tell application \"Terminal\" to count windows")
        }

        let failed = OsascriptRunner(commands: FakeTerminalCommandRunner { _, _, _ in
            CommandResult(status: 1, stderr: Data("syntax error".utf8))
        })
        await #expect(throws: TerminalError.scriptFailed("syntax error")) {
            _ = try await failed.run("bad")
        }
    }

    @Test func testITermDriverInjectAndUnsupported() async throws {
        let scripts = FakeScriptRunner()
        let driver = ITermDriver(scripts: scripts)
        try await driver.inject(tty: "/dev/ttys004", text: #"hi "there""#)
        #expect(scripts.scripts.count == 1)
        #expect(scripts.scripts[0].contains(#"tell application "iTerm2""#))
        #expect(scripts.scripts[0].contains(#"if (tty of s) is "/dev/ttys004""#))
        #expect(scripts.scripts[0].contains(#"write text "hi \"there\"""#))

        await #expect(throws: TerminalError.unsupported) { try await driver.sendInterrupt(tty: "/dev/ttys004") }
        await #expect(throws: TerminalError.unsupported) { try await driver.focus(tty: "/dev/ttys004") }
        await #expect(throws: TerminalError.unsupported) { try await driver.open(dir: "/tmp") }
    }

    @Test func testProcessTerminalCommandRunnerPipesStdin() async throws {
        let runner = ProcessTerminalCommandRunner()
        let res = try await runner.run("/bin/cat", [], stdin: Data("hello-stdin".utf8), timeout: .seconds(5))
        #expect(res.status == 0)
        #expect(res.stdout == Data("hello-stdin".utf8))
    }
}

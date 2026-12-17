import Foundation
import LedgeCore

public enum TerminalError: Error, Sendable, Equatable {
    case invalidTTY
    case invalidDirectory
    case noMatchingTab
    case ambiguousTab(Int)
    case automationDenied
    case unsupported
    case scriptFailed(String)
    /// A permission dialog is open, where a Return would confirm its first option.
    case blocked
}

public protocol TerminalDriving: Sendable {
    /// `stillSafe` is asked immediately before every keystroke or Return; `false` throws `blocked`.
    func inject(tty: String, text: String, stillSafe: @escaping @Sendable () async -> Bool) async throws
    func sendInterrupt(tty: String) async throws
    func focus(tty: String) async throws
    func open(dir: String) async throws
}

enum TerminalValidation {
    static func validateTTY(_ tty: String) throws {
        guard tty.hasPrefix("/dev/ttys") else { throw TerminalError.invalidTTY }
        let suffix = tty.dropFirst("/dev/ttys".count)
        guard !suffix.isEmpty, suffix.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            throw TerminalError.invalidTTY
        }
    }

    static func validateDirectory(_ dir: String) throws {
        guard !dir.isEmpty, dir.hasPrefix("/") else { throw TerminalError.invalidDirectory }
        for scalar in dir.unicodeScalars {
            let v = scalar.value
            if v < 0x20 || v == 0x7F || (v >= 0x80 && v <= 0x9F) {
                throw TerminalError.invalidDirectory
            }
        }
    }

    static func require(_ stillSafe: @Sendable () async -> Bool) async throws {
        guard await stillSafe() else { throw TerminalError.blocked }
    }

    static func parseScriptOutcome(_ reply: String) throws {
        if reply == "OK" { return }
        if reply.hasPrefix("ERR:") {
            let count = Int(reply.dropFirst(4)) ?? 0
            if count == 0 { throw TerminalError.noMatchingTab }
            throw TerminalError.ambiguousTab(count)
        }
        throw TerminalError.scriptFailed(reply)
    }
}

/// Terminal.app driver using exact-tty lookup and S2's two-step submit (`text`, 0.5 s delay, bare Enter).
public struct TerminalAppDriver: TerminalDriving {
    private let scripts: ScriptRunning
    private let clock: LedgeClock

    public init(scripts: ScriptRunning = OsascriptRunner(), clock: LedgeClock = SystemClock()) {
        self.scripts = scripts
        self.clock = clock
    }

    public static func injectScript(tty: String, text: String) throws -> String {
        try TerminalValidation.validateTTY(tty)
        let escaped = appleScriptEscape(text)
        return """
        tell application "Terminal"
        \tset matches to {}
        \trepeat with w in windows
        \t\trepeat with t in tabs of w
        \t\t\tif (tty of t) is "\(tty)" then set end of matches to t
        \t\tend repeat
        \tend repeat
        \tif (count of matches) is not 1 then return "ERR:" & (count of matches)
        \tdo script "\(escaped)" in item 1 of matches
        \treturn "OK"
        end tell
        """
    }

    public static func interruptScript(tty: String) throws -> String {
        try TerminalValidation.validateTTY(tty)
        return """
        tell application "Terminal"
        \tset matches to {}
        \trepeat with w in windows
        \t\trepeat with t in tabs of w
        \t\t\tif (tty of t) is "\(tty)" then set end of matches to t
        \t\tend repeat
        \tend repeat
        \tif (count of matches) is not 1 then return "ERR:" & (count of matches)
        \tdo script (ASCII character 3) in item 1 of matches
        \treturn "OK"
        end tell
        """
    }

    public static func focusScript(tty: String) throws -> String {
        try TerminalValidation.validateTTY(tty)
        return """
        tell application "Terminal"
        \tset matches to {}
        \tset matchWins to {}
        \trepeat with w in windows
        \t\trepeat with t in tabs of w
        \t\t\tif (tty of t) is "\(tty)" then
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
    }

    public static func openScript(dir: String) throws -> String {
        try TerminalValidation.validateDirectory(dir)
        let cmd = appleScriptEscape("cd \(shellQuote(dir)) && claude")
        return """
        tell application "Terminal"
        \tdo script "\(cmd)"
        \treturn "OK"
        end tell
        """
    }

    public func inject(tty: String, text: String, stillSafe: @escaping @Sendable () async -> Bool) async throws {
        let first = try Self.injectScript(tty: tty, text: text)
        try await TerminalValidation.require(stillSafe)
        try TerminalValidation.parseScriptOutcome(try await scripts.run(first))
        try await clock.sleep(for: .milliseconds(500))
        let enter = try Self.injectScript(tty: tty, text: "")
        try await TerminalValidation.require(stillSafe)
        try TerminalValidation.parseScriptOutcome(try await scripts.run(enter))
    }

    public func sendInterrupt(tty: String) async throws {
        let script = try Self.interruptScript(tty: tty)
        try TerminalValidation.parseScriptOutcome(try await scripts.run(script))
    }

    public func focus(tty: String) async throws {
        let script = try Self.focusScript(tty: tty)
        try TerminalValidation.parseScriptOutcome(try await scripts.run(script))
    }

    public func open(dir: String) async throws {
        let script = try Self.openScript(dir: dir)
        try TerminalValidation.parseScriptOutcome(try await scripts.run(script))
    }
}

/// iTerm2 driver (P2: inject only, untested live).
public struct ITermDriver: TerminalDriving {
    private let scripts: ScriptRunning

    public init(scripts: ScriptRunning = OsascriptRunner()) {
        self.scripts = scripts
    }

    public static func injectScript(tty: String, text: String) throws -> String {
        try TerminalValidation.validateTTY(tty)
        let escaped = appleScriptEscape(text)
        return """
        tell application "iTerm2"
        \tset matches to {}
        \trepeat with w in windows
        \t\trepeat with t in tabs of w
        \t\t\trepeat with s in sessions of t
        \t\t\t\tif (tty of s) is "\(tty)" then set end of matches to s
        \t\t\tend repeat
        \t\tend repeat
        \tend repeat
        \tif (count of matches) is not 1 then return "ERR:" & (count of matches)
        \ttell item 1 of matches to write text "\(escaped)"
        \treturn "OK"
        end tell
        """
    }

    public func inject(tty: String, text: String, stillSafe: @escaping @Sendable () async -> Bool) async throws {
        let script = try Self.injectScript(tty: tty, text: text)
        try await TerminalValidation.require(stillSafe)
        try TerminalValidation.parseScriptOutcome(try await scripts.run(script))
    }

    public func sendInterrupt(tty: String) async throws { throw TerminalError.unsupported }
    public func focus(tty: String) async throws { throw TerminalError.unsupported }
    public func open(dir: String) async throws { throw TerminalError.unsupported }
}

/// tmux driver using `list-panes` exact tty match and `send-keys`.
public struct TmuxDriver: TerminalDriving {
    private static let defaultSearchPaths = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux"]
    private let commands: TerminalCommandRunning
    private let tmuxPathOverride: String?
    private let isExecutable: @Sendable (String) -> Bool

    public init(
        commands: TerminalCommandRunning = ProcessTerminalCommandRunner(),
        tmuxPath: String? = nil,
        isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) {
        self.commands = commands
        self.tmuxPathOverride = tmuxPath
        self.isExecutable = isExecutable
    }

    private func resolveTmux() throws -> String {
        if let tmuxPathOverride { return tmuxPathOverride }
        for path in Self.defaultSearchPaths where isExecutable(path) {
            return path
        }
        throw TerminalError.unsupported
    }

    private func findPane(tty: String, tmux: String) async throws -> String {
        let res = try await commands.run(tmux, ["list-panes", "-a", "-F", "#{pane_tty}\t#{pane_id}"], stdin: nil, timeout: .seconds(5))
        guard res.status == 0 else { throw TerminalError.noMatchingTab }
        let out = String(data: res.stdout, encoding: .utf8) ?? ""
        let panes = out.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line -> String? in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0] == tty else { return nil }
            return String(parts[1])
        }
        if panes.isEmpty { throw TerminalError.noMatchingTab }
        if panes.count > 1 { throw TerminalError.ambiguousTab(panes.count) }
        return panes[0]
    }

    private func runSendKeys(_ tmux: String, args: [String]) async throws {
        let res = try await commands.run(tmux, args, stdin: nil, timeout: .seconds(5))
        guard res.status == 0 else {
            let err = String(data: res.stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw TerminalError.scriptFailed(err)
        }
    }

    public func inject(tty: String, text: String, stillSafe: @escaping @Sendable () async -> Bool) async throws {
        try TerminalValidation.validateTTY(tty)
        let tmux = try resolveTmux()
        let pane = try await findPane(tty: tty, tmux: tmux)
        try await TerminalValidation.require(stillSafe)
        try await runSendKeys(tmux, args: ["send-keys", "-t", pane, "-l", "--", text])
        try await TerminalValidation.require(stillSafe)
        try await runSendKeys(tmux, args: ["send-keys", "-t", pane, "Enter"])
    }

    public func sendInterrupt(tty: String) async throws {
        try TerminalValidation.validateTTY(tty)
        let tmux = try resolveTmux()
        let pane = try await findPane(tty: tty, tmux: tmux)
        try await runSendKeys(tmux, args: ["send-keys", "-t", pane, "C-c"])
    }

    public func focus(tty: String) async throws {
        try TerminalValidation.validateTTY(tty)
        let tmux = try resolveTmux()
        let pane = try await findPane(tty: tty, tmux: tmux)
        try await runSendKeys(tmux, args: ["select-window", "-t", pane])
        try await runSendKeys(tmux, args: ["select-pane", "-t", pane])
    }

    public func open(dir: String) async throws { throw TerminalError.unsupported }
}

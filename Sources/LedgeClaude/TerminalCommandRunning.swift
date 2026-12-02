import AppKit
import Foundation
import LedgeCore

/// Subprocess runner supporting optional stdin data and `Duration` timeout (used by C5 and C7).
public protocol TerminalCommandRunning: Sendable {
    func run(_ exe: String, _ args: [String], stdin: Data?, timeout: Duration) async throws -> CommandResult
}

public struct ProcessTerminalCommandRunner: TerminalCommandRunning {
    private let clock: LedgeClock

    public init(clock: LedgeClock = SystemClock()) {
        self.clock = clock
    }

    public func run(_ exe: String, _ args: [String], stdin: Data?, timeout: Duration) async throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = args
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err

        let inPipe: Pipe?
        if stdin != nil {
            let p = Pipe()
            process.standardInput = p
            inPipe = p
        } else {
            process.standardInput = FileHandle.nullDevice
            inPipe = nil
        }

        let exited = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in exited.continuation.finish() }
        do {
            try process.run()
        } catch {
            throw CommandError.launchFailed(exe)
        }

        if let stdin, let inPipe {
            let handle = inPipe.fileHandleForWriting
            Task.detached {
                do {
                    try handle.write(contentsOf: stdin)
                } catch {}
                try? handle.close()
            }
        }

        let outTask = Task.detached { out.fileHandleForReading.readDataToEndOfFile() }
        let errTask = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }
        let timedOut = RunnerTimeoutFlag()
        let pid = process.processIdentifier
        let clock = clock
        let killer = Task {
            try await clock.sleep(for: timeout)
            timedOut.set()
            process.terminate()
            try await clock.sleep(for: .milliseconds(200))
            if process.isRunning { kill(pid, SIGKILL) }
        }

        await withTaskCancellationHandler {
            for await _ in exited.stream {}
        } onCancel: {
            process.terminate()
        }
        killer.cancel()
        let stdout = await outTask.value
        let stderr = await errTask.value
        if timedOut.value { throw CommandError.timedOut(exe) }
        return CommandResult(status: process.terminationStatus, stdout: stdout, stderr: stderr)
    }
}

private final class RunnerTimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    func set() { lock.withLock { v = true } }
    var value: Bool { lock.withLock { v } }
}

/// Runs an AppleScript source string and returns stdout trimmed.
public protocol ScriptRunning: Sendable {
    func run(_ script: String) async throws -> String
}

/// Pipes AppleScript source over stdin to `/usr/bin/osascript -` so prompt text never appears in `ps`.
public struct OsascriptRunner: ScriptRunning {
    private let commands: TerminalCommandRunning
    private let timeout: Duration

    public init(commands: TerminalCommandRunning = ProcessTerminalCommandRunner(), timeout: Duration = .seconds(10)) {
        self.commands = commands
        self.timeout = timeout
    }

    public func run(_ script: String) async throws -> String {
        let result = try await commands.run("/usr/bin/osascript", ["-"], stdin: Data(script.utf8), timeout: timeout)
        if result.status != 0 {
            let stderr = String(data: result.stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if stderr.contains("-1743") || stderr.localizedCaseInsensitiveContains("Not authorized to send Apple events") {
                throw TerminalError.automationDenied
            }
            throw TerminalError.scriptFailed(stderr)
        }
        return String(data: result.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

public protocol ClipboardWriting: Sendable {
    func write(_ text: String)
}

/// Writes to the system pasteboard, tagged transient so Ledge's own clipboard history ignores it.
public struct PasteboardClipboardWriter: ClipboardWriting {
    public init() {}

    public func write(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
    }
}

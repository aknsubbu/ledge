import Foundation

public struct CommandResult: Sendable, Equatable {
    public var status: Int32
    public var stdout: Data
    public var stderr: Data
    public init(status: Int32, stdout: Data = Data(), stderr: Data = Data()) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum CommandError: Error, Sendable, Equatable {
    case timedOut(String)
    case launchFailed(String)
}

/// Seam over `Process` so services (git, lsof, pmset, shortcuts, osascript) are testable with fakes.
public protocol CommandRunning: Sendable {
    func run(_ exe: String, _ args: [String], timeout: TimeInterval) async throws -> CommandResult
}

public struct ProcessCommandRunner: CommandRunning {
    public init() {}

    public func run(_ exe: String, _ args: [String], timeout: TimeInterval) async throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = args
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        let exited = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in exited.continuation.finish() }
        do { try process.run() } catch { throw CommandError.launchFailed(exe) }

        let outTask = Task.detached { out.fileHandleForReading.readDataToEndOfFile() }
        let errTask = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }
        let timedOut = TimeoutFlag()
        let pid = process.processIdentifier
        let killer = Task {
            try await Task.sleep(for: .seconds(timeout))
            timedOut.set()
            process.terminate()
            try await Task.sleep(for: .milliseconds(200))
            if process.isRunning { kill(pid, SIGKILL) }
        }
        // Cancellation ends AsyncStream iteration. Keep the exit wait independent so that
        // a cancelled caller still waits for Foundation to reap the child before reading its status.
        let waitForExit = Task.detached {
            for await _ in exited.stream {}
        }
        await withTaskCancellationHandler {
            await waitForExit.value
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

private final class TimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    func set() { lock.withLock { v = true } }
    var value: Bool { lock.withLock { v } }
}

/// Test double: answers every call from a closure and records the calls.
public final class FakeCommandRunner: CommandRunning, @unchecked Sendable {
    public typealias Handler = @Sendable (_ exe: String, _ args: [String]) throws -> CommandResult
    private let lock = NSLock()
    private var _calls: [(exe: String, args: [String])] = []
    private let handler: Handler

    public init(_ handler: @escaping Handler = { _, _ in CommandResult(status: 0) }) { self.handler = handler }

    public var calls: [(exe: String, args: [String])] { lock.withLock { _calls } }

    public func run(_ exe: String, _ args: [String], timeout: TimeInterval) async throws -> CommandResult {
        lock.withLock { _calls.append((exe, args)) }
        return try handler(exe, args)
    }
}

import Foundation
import LedgeCore

/// Checks whether a filesystem path is an existing directory.
public protocol DirectoryChecking: Sendable {
    func isDirectory(_ path: String) -> Bool
}

public struct FileManagerDirectoryChecker: DirectoryChecking {
    public init() {}

    public func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }
}

/// Subprocess runner supporting an explicit working directory (`cwd`) and `TimeInterval` timeout.
public protocol ManagedCommandRunning: Sendable {
    func run(_ exe: String, _ args: [String], cwd: String?, timeout: TimeInterval) async throws -> CommandResult
}

public struct ProcessManagedCommandRunner: ManagedCommandRunning {
    private let clock: LedgeClock

    public init(clock: LedgeClock = SystemClock()) {
        self.clock = clock
    }

    public func run(_ exe: String, _ args: [String], cwd: String?, timeout: TimeInterval) async throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = args
        if let cwd {
            process.currentDirectoryURL = URL(fileURLWithPath: cwd, isDirectory: true)
        }
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        let exited = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in exited.continuation.finish() }
        do {
            try process.run()
        } catch {
            throw CommandError.launchFailed(exe)
        }

        let outTask = Task.detached { out.fileHandleForReading.readDataToEndOfFile() }
        let errTask = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }
        let timedOut = ManagedTimeoutFlag()
        let pid = process.processIdentifier
        let clock = clock
        let killer = Task {
            try await clock.sleep(for: .seconds(timeout))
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

private final class ManagedTimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    func set() { lock.withLock { v = true } }
    var value: Bool { lock.withLock { v } }
}

/// Locates the `claude` CLI in standard install locations (GUI app PATH is minimal).
public struct ClaudeBinaryLocator: Sendable {
    private let candidatePaths: [String]
    private let isExecutable: @Sendable (String) -> Bool

    public init(
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) {
        self.candidatePaths = [
            (homeDirectory as NSString).appendingPathComponent(".local/bin/claude"),
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            (homeDirectory as NSString).appendingPathComponent(".claude/local/claude"),
        ]
        self.isExecutable = isExecutable
    }

    public func locate() -> String? {
        candidatePaths.first { isExecutable($0) }
    }
}

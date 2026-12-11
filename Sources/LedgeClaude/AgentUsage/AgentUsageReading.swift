import Darwin
import Foundation
import LedgeProto

public protocol AgentUsageReading: Sendable {
    var agent: AgentKind { get }
    func read() async throws -> [AgentUsageWindow]
}

public enum AgentUsageError: Error, Equatable, Sendable {
    case failed(String)
    case timedOut
    case unsupportedVersion
}

/// Manages a short-lived stdio child process for reading agent usage, enforcing a timeout and always stopping the process.
final class AgentStdioSession: @unchecked Sendable {
    let chunks: AsyncStream<Data>

    private let executable: String
    private let process: Process
    private let inPipe: Pipe
    private let outPipe: Pipe
    private let errPipe: Pipe
    private let outSource: DispatchSourceRead
    private let errSource: DispatchSourceRead
    private let chunksContinuation: AsyncStream<Data>.Continuation
    private let exitedStream: AsyncStream<Void>
    private let stderrBuffer = BoundedDataBuffer(limit: 16 * 1024)
    private let lock = NSLock()
    private var stdinClosed = false
    private var stopTask: Task<Void, Never>?

    private init(executable: String, arguments: [String]) throws {
        self.executable = executable
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe

        let exited = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in exited.continuation.finish() }

        let inFd = inPipe.fileHandleForWriting.fileDescriptor
        _ = fcntl(inFd, F_SETNOSIGPIPE, 1)

        let outFd = outPipe.fileHandleForReading.fileDescriptor
        let errFd = errPipe.fileHandleForReading.fileDescriptor
        _ = fcntl(outFd, F_SETFL, fcntl(outFd, F_GETFL) | O_NONBLOCK)
        _ = fcntl(errFd, F_SETFL, fcntl(errFd, F_GETFL) | O_NONBLOCK)

        let chunksPair = AsyncStream<Data>.makeStream()
        let ioQueue = DispatchQueue(label: "ledge.agent-usage.stdio", qos: .utility)

        let outSource = DispatchSource.makeReadSource(fileDescriptor: outFd, queue: ioQueue)
        outSource.setEventHandler {
            Self.drainReadable(fd: outFd, source: outSource) { data in
                chunksPair.continuation.yield(data)
            } onEOF: {
                chunksPair.continuation.finish()
            }
        }
        outSource.setCancelHandler {
            _ = outPipe
            chunksPair.continuation.finish()
        }

        let stderrBuf = self.stderrBuffer
        let errSource = DispatchSource.makeReadSource(fileDescriptor: errFd, queue: ioQueue)
        errSource.setEventHandler {
            Self.drainReadable(fd: errFd, source: errSource) { data in
                stderrBuf.append(data)
            } onEOF: {}
        }
        errSource.setCancelHandler {
            _ = errPipe
        }

        do {
            try process.run()
        } catch {
            outSource.cancel()
            errSource.cancel()
            outSource.resume()
            errSource.resume()
            exited.continuation.finish()
            throw AgentUsageError.failed("failed to launch \(executable): \(error.localizedDescription)")
        }

        self.process = process
        self.inPipe = inPipe
        self.outPipe = outPipe
        self.errPipe = errPipe
        self.outSource = outSource
        self.errSource = errSource
        self.chunks = chunksPair.stream
        self.chunksContinuation = chunksPair.continuation
        self.exitedStream = exited.stream

        outSource.resume()
        errSource.resume()
    }

    private static func drainReadable(
        fd: Int32,
        source: DispatchSourceRead,
        onData: (Data) -> Void,
        onEOF: () -> Void
    ) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n > 0 {
                onData(Data(buffer[0..<n]))
            } else if n == 0 {
                source.cancel()
                onEOF()
                return
            } else {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK { return }
                source.cancel()
                onEOF()
                return
            }
        }
    }

    func write(_ data: Data) throws {
        do {
            try inPipe.fileHandleForWriting.write(contentsOf: data)
        } catch {
            throw AgentUsageError.failed("failed writing to \(executable): \(error.localizedDescription)")
        }
    }

    func failureDetail(_ prefix: String) -> AgentUsageError {
        let stderrText = stderrBuffer.utf8Trimmed()
        if !stderrText.isEmpty {
            return .failed("\(prefix): \(stderrText)")
        }
        if !process.isRunning {
            return .failed("\(prefix) (exit status \(process.terminationStatus))")
        }
        return .failed(prefix)
    }

    func stop() async {
        let task = lock.withLock { () -> Task<Void, Never> in
            if let existing = stopTask { return existing }
            let t = Task {
                self.closeStdin()
                self.outSource.cancel()
                self.errSource.cancel()
                if self.process.isRunning {
                    self.process.terminate()
                    let deadline = ContinuousClock.now + .milliseconds(100)
                    while self.process.isRunning && ContinuousClock.now < deadline {
                        try? await Task.sleep(for: .milliseconds(10))
                    }
                    if self.process.isRunning {
                        kill(self.process.processIdentifier, SIGKILL)
                    }
                }
                for await _ in self.exitedStream {}
            }
            stopTask = t
            return t
        }
        await task.value
    }

    private func closeStdin() {
        let shouldClose = lock.withLock { () -> Bool in
            if stdinClosed { return false }
            stdinClosed = true
            return true
        }
        if shouldClose {
            try? inPipe.fileHandleForWriting.close()
        }
    }

    static func run<T: Sendable>(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        operation: @Sendable (AgentStdioSession) async throws -> T
    ) async throws -> T {
        let session = try AgentStdioSession(executable: executable, arguments: arguments)
        let timedOut = TimeoutFlag()
        let killer = Task {
            try await Task.sleep(for: .seconds(max(0, timeout)))
            timedOut.set()
            await session.stop()
        }
        do {
            let result = try await withTaskCancellationHandler {
                try await operation(session)
            } onCancel: {
                Task { await session.stop() }
            }
            killer.cancel()
            await session.stop()
            if timedOut.value { throw AgentUsageError.timedOut }
            return result
        } catch {
            killer.cancel()
            await session.stop()
            if timedOut.value { throw AgentUsageError.timedOut }
            throw error
        }
    }
}

func formatRPCError(_ error: JSONValue) -> String {
    if let msg = error["message"]?.stringValue, !msg.isEmpty { return msg }
    if let msg = error.stringValue, !msg.isEmpty { return msg }
    return "RPC error"
}

func clampUsedPct(_ raw: Double) -> Double? {
    guard raw.isFinite else { return nil }
    return min(max(raw, 0), 100)
}

private final class TimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.withLock { flag = true } }
    var value: Bool { lock.withLock { flag } }
}

private final class BoundedDataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var data = Data()

    init(limit: Int) { self.limit = limit }

    func append(_ chunk: Data) {
        lock.withLock {
            let remaining = limit - data.count
            guard remaining > 0 else { return }
            data.append(chunk.prefix(remaining))
        }
    }

    func utf8Trimmed() -> String {
        let copy = lock.withLock { data }
        return String(decoding: copy, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

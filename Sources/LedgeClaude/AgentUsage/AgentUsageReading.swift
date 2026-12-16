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
    static let defaultMaxOutputBytes = 4 * 1024 * 1024

    let chunks: AsyncStream<Data>

    private let executable: String
    private let pid: pid_t
    private let maxOutputBytes: Int
    private let outSource: DispatchSourceRead
    private let errSource: DispatchSourceRead
    private let procSource: DispatchSourceProcess
    private let chunksContinuation: AsyncStream<Data>.Continuation
    private let exitedContinuation: AsyncStream<Int32>.Continuation
    private let exitTask: Task<Int32, Never>
    private let stderrBuffer = BoundedDataBuffer(limit: 16 * 1024)
    private let overflowFlag = AtomicFlag()
    private let lock = NSLock()
    private let reapLock = NSLock()
    private let stdinLock = NSLock()
    private var inWriteFd: Int32
    private var stdinClosed = false
    private var stdoutBytes = 0
    private var reaped = false
    private var exitStatus: Int32?
    private var stopTask: Task<Void, Never>?

    var didOverflow: Bool { overflowFlag.value }

    private var isReaped: Bool {
        lock.withLock { reaped }
    }

    private init(executable: String, arguments: [String], maxOutputBytes: Int) throws {
        self.executable = executable
        self.maxOutputBytes = maxOutputBytes

        let inPipe = try Self.makePipe()
        let outPipe: (readFd: Int32, writeFd: Int32)
        do {
            outPipe = try Self.makePipe()
        } catch {
            Darwin.close(inPipe.readFd)
            Darwin.close(inPipe.writeFd)
            throw error
        }
        let errPipe: (readFd: Int32, writeFd: Int32)
        do {
            errPipe = try Self.makePipe()
        } catch {
            Darwin.close(inPipe.readFd)
            Darwin.close(inPipe.writeFd)
            Darwin.close(outPipe.readFd)
            Darwin.close(outPipe.writeFd)
            throw error
        }

        _ = fcntl(inPipe.writeFd, F_SETNOSIGPIPE, 1)
        _ = fcntl(inPipe.writeFd, F_SETFL, fcntl(inPipe.writeFd, F_GETFL) | O_NONBLOCK)
        _ = fcntl(outPipe.readFd, F_SETFL, fcntl(outPipe.readFd, F_GETFL) | O_NONBLOCK)
        _ = fcntl(errPipe.readFd, F_SETFL, fcntl(errPipe.readFd, F_GETFL) | O_NONBLOCK)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, inPipe.readFd, STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, outPipe.writeFd, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, errPipe.writeFd, STDERR_FILENO)

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        // Launch in a dedicated process group, close extra fds, and reset signal defaults/mask like Process.
        posix_spawnattr_setpgroup(&attr, 0)
        var sigdef = sigset_t()
        sigfillset(&sigdef)
        posix_spawnattr_setsigdefault(&attr, &sigdef)
        var sigmask = sigset_t()
        sigemptyset(&sigmask)
        posix_spawnattr_setsigmask(&attr, &sigmask)
        posix_spawnattr_setflags(
            &attr,
            Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)
        )

        let cArgs = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { cArgs.forEach { free($0) } }

        var spawnedPid: pid_t = 0
        let spawnRc = posix_spawn(&spawnedPid, executable, &actions, &attr, cArgs, environ)

        Darwin.close(inPipe.readFd)
        Darwin.close(outPipe.writeFd)
        Darwin.close(errPipe.writeFd)

        guard spawnRc == 0 else {
            Darwin.close(inPipe.writeFd)
            Darwin.close(outPipe.readFd)
            Darwin.close(errPipe.readFd)
            throw AgentUsageError.failed("failed to launch \(executable): \(String(cString: strerror(spawnRc)))")
        }

        let exitedPair = AsyncStream<Int32>.makeStream()
        let exitTask = Task {
            var last: Int32 = -1
            for await status in exitedPair.stream {
                last = status
            }
            return last
        }

        let chunksPair = AsyncStream<Data>.makeStream()
        let ioQueue = DispatchQueue(label: "ledge.agent-usage.stdio", qos: .utility)

        let outReadFd = outPipe.readFd
        let errReadFd = errPipe.readFd
        let outSource = DispatchSource.makeReadSource(fileDescriptor: outReadFd, queue: ioQueue)
        let errSource = DispatchSource.makeReadSource(fileDescriptor: errReadFd, queue: ioQueue)
        let procSource = DispatchSource.makeProcessSource(identifier: spawnedPid, eventMask: .exit, queue: ioQueue)

        self.pid = spawnedPid
        self.inWriteFd = inPipe.writeFd
        self.outSource = outSource
        self.errSource = errSource
        self.procSource = procSource
        self.chunks = chunksPair.stream
        self.chunksContinuation = chunksPair.continuation
        self.exitedContinuation = exitedPair.continuation
        self.exitTask = exitTask

        outSource.setEventHandler { [weak self] in
            guard let self else { return }
            Self.drainReadable(fd: outReadFd, source: outSource) { data in
                if self.recordStdoutBytes(data.count) {
                    chunksPair.continuation.yield(data)
                    return true
                }
                self.overflowFlag.set()
                outSource.cancel()
                chunksPair.continuation.finish()
                Task { await self.stop() }
                return false
            } onEOF: {
                chunksPair.continuation.finish()
            }
        }
        outSource.setCancelHandler {
            Darwin.close(outReadFd)
            chunksPair.continuation.finish()
        }

        let stderrBuf = self.stderrBuffer
        errSource.setEventHandler {
            Self.drainReadable(fd: errReadFd, source: errSource) { data in
                stderrBuf.append(data)
                return true
            } onEOF: {}
        }
        errSource.setCancelHandler {
            Darwin.close(errReadFd)
        }

        procSource.setEventHandler { [weak self] in
            self?.reapIfExited(blockingFallback: true)
        }
        procSource.setCancelHandler {}

        outSource.resume()
        errSource.resume()
        procSource.resume()
        reapIfExited(blockingFallback: false)
    }

    deinit {
        closeStdin()
    }

    private static func makePipe() throws -> (readFd: Int32, writeFd: Int32) {
        var fds: [Int32] = [-1, -1]
        guard Darwin.pipe(&fds) == 0 else {
            throw AgentUsageError.failed("failed to create pipe: \(String(cString: strerror(errno)))")
        }
        _ = fcntl(fds[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(fds[1], F_SETFD, FD_CLOEXEC)
        return (fds[0], fds[1])
    }

    private func recordStdoutBytes(_ count: Int) -> Bool {
        lock.withLock {
            let next = stdoutBytes + count
            guard next <= maxOutputBytes else { return false }
            stdoutBytes = next
            return true
        }
    }

    private static func drainReadable(
        fd: Int32,
        source: DispatchSourceRead,
        onData: (Data) -> Bool,
        onEOF: () -> Void
    ) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n > 0 {
                if !onData(Data(buffer[0..<n])) {
                    return
                }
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
        try stdinLock.withLock {
            guard !stdinClosed, inWriteFd >= 0 else {
                throw AgentUsageError.failed("failed writing to \(executable): stdin closed")
            }
            try data.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return }
                var offset = 0
                while offset < rawBuffer.count {
                    let n = Darwin.write(inWriteFd, base.advanced(by: offset), rawBuffer.count - offset)
                    if n > 0 {
                        offset += n
                    } else if n < 0 {
                        let err = errno
                        if err == EINTR { continue }
                        if err == EAGAIN || err == EWOULDBLOCK {
                            throw AgentUsageError.failed("failed writing to \(executable): write would block")
                        }
                        throw AgentUsageError.failed("failed writing to \(executable): \(String(cString: strerror(err)))")
                    } else {
                        throw AgentUsageError.failed("failed writing to \(executable): short write")
                    }
                }
            }
        }
    }

    func waitForExit() async -> Int32 {
        await exitTask.value
    }

    func failureDetail(_ prefix: String) -> AgentUsageError {
        let stderrText = stderrBuffer.utf8Trimmed()
        if !stderrText.isEmpty {
            return .failed("\(prefix): \(stderrText)")
        }
        reapIfExited(blockingFallback: false)
        if let status = lock.withLock({ exitStatus }) {
            return .failed("\(prefix) (exit status \(status))")
        }
        return .failed(prefix)
    }

    private func reapIfExited(blockingFallback: Bool) {
        reapLock.lock()
        defer { reapLock.unlock() }
        if lock.withLock({ reaped }) { return }
        var rawStatus: Int32 = 0
        var flags = WNOHANG
        while true {
            let r = waitpid(pid, &rawStatus, flags)
            if r == pid {
                let decoded = Self.decodeExitStatus(rawStatus)
                lock.withLock {
                    if !reaped {
                        reaped = true
                        exitStatus = decoded
                    }
                }
                procSource.cancel()
                exitedContinuation.yield(decoded)
                exitedContinuation.finish()
                return
            } else if r == 0 {
                if blockingFallback && flags == WNOHANG {
                    flags = 0
                    continue
                }
                return
            } else {
                if errno == EINTR { continue }
                if errno == ECHILD {
                    lock.withLock {
                        if !reaped {
                            reaped = true
                            if exitStatus == nil { exitStatus = -1 }
                        }
                    }
                    procSource.cancel()
                    exitedContinuation.yield(-1)
                    exitedContinuation.finish()
                }
                return
            }
        }
    }

    private static func decodeExitStatus(_ rawStatus: Int32) -> Int32 {
        let low = rawStatus & 0x7F
        if low == 0 {
            return (rawStatus >> 8) & 0xFF
        }
        return 128 + low
    }

    private static func groupHasMembers(_ pgid: pid_t) -> Bool {
        Darwin.kill(-pgid, 0) == 0
    }

    func stop() async {
        let task = lock.withLock { () -> Task<Void, Never> in
            if let existing = stopTask { return existing }
            let t = Task {
                self.closeStdin()
                self.outSource.cancel()
                self.errSource.cancel()
                let ownPgid = getpgrp()
                let targetGroupValid = self.pid > 1 && self.pid != ownPgid
                if targetGroupValid && (!self.isReaped || Self.groupHasMembers(self.pid)) {
                    _ = Darwin.kill(-self.pid, SIGTERM)
                    if !self.isReaped {
                        _ = Darwin.kill(self.pid, SIGTERM)
                    }
                    let deadline = ContinuousClock.now + .milliseconds(100)
                    while (!self.isReaped || Self.groupHasMembers(self.pid)) && ContinuousClock.now < deadline {
                        try? await Task.sleep(for: .milliseconds(10))
                    }
                    if !self.isReaped || Self.groupHasMembers(self.pid) {
                        _ = Darwin.kill(-self.pid, SIGKILL)
                        if !self.isReaped {
                            _ = Darwin.kill(self.pid, SIGKILL)
                        }
                        let killDeadline = ContinuousClock.now + .milliseconds(200)
                        while Self.groupHasMembers(self.pid) && ContinuousClock.now < killDeadline {
                            try? await Task.sleep(for: .milliseconds(5))
                        }
                    }
                }
                _ = await self.waitForExit()
            }
            stopTask = t
            return t
        }
        await task.value
    }

    private func closeStdin() {
        stdinLock.withLock {
            guard !stdinClosed else { return }
            stdinClosed = true
            if inWriteFd >= 0 {
                Darwin.close(inWriteFd)
                inWriteFd = -1
            }
        }
    }

    static func run<T: Sendable>(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        maxOutputBytes: Int = defaultMaxOutputBytes,
        operation: @Sendable (AgentStdioSession) async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        let session = try AgentStdioSession(executable: executable, arguments: arguments, maxOutputBytes: maxOutputBytes)
        let timedOut = AtomicFlag()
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
            if session.didOverflow {
                throw AgentUsageError.failed("probe output exceeded \(maxOutputBytes) bytes")
            }
            if timedOut.value { throw AgentUsageError.timedOut }
            if Task.isCancelled { throw CancellationError() }
            return result
        } catch {
            killer.cancel()
            await session.stop()
            if session.didOverflow {
                throw AgentUsageError.failed("probe output exceeded \(maxOutputBytes) bytes")
            }
            if timedOut.value { throw AgentUsageError.timedOut }
            if Task.isCancelled && !(error is CancellationError) { throw CancellationError() }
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
    guard raw.isFinite, raw >= 0 else { return nil }
    return min(raw, 100)
}

private final class AtomicFlag: @unchecked Sendable {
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

import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeClaude

final class FakeScriptRunner: ScriptRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _scripts: [String] = []
    private var handler: @Sendable (String) throws -> String

    init(_ handler: @escaping @Sendable (String) throws -> String = { _ in "OK" }) {
        self.handler = handler
    }

    var scripts: [String] { lock.withLock { _scripts } }

    func run(_ script: String) async throws -> String {
        lock.withLock { _scripts.append(script) }
        return try handler(script)
    }
}

final class FakeTerminalCommandRunner: TerminalCommandRunning, @unchecked Sendable {
    struct Call: Sendable, Equatable {
        let exe: String
        let args: [String]
        let stdin: Data?
    }

    private let lock = NSLock()
    private var _calls: [Call] = []
    private let handler: @Sendable (String, [String], Data?) throws -> CommandResult

    init(_ handler: @escaping @Sendable (String, [String], Data?) throws -> CommandResult = { _, _, _ in CommandResult(status: 0) }) {
        self.handler = handler
    }

    var calls: [Call] { lock.withLock { _calls } }

    func run(_ exe: String, _ args: [String], stdin: Data?, timeout: Duration) async throws -> CommandResult {
        lock.withLock { _calls.append(Call(exe: exe, args: args, stdin: stdin)) }
        return try handler(exe, args, stdin)
    }
}

final class FakeClipboard: ClipboardWriting, @unchecked Sendable {
    private let lock = NSLock()
    private var _written: [String] = []
    var written: [String] { lock.withLock { _written } }
    func write(_ text: String) { lock.withLock { _written.append(text) } }
}

final class FakeTerminalDriver: TerminalDriving, @unchecked Sendable {
    enum Event: Sendable, Equatable {
        case inject(tty: String, text: String)
        case interrupt(tty: String)
        case focus(tty: String)
        case open(dir: String)
    }

    private let lock = NSLock()
    private var _events: [Event] = []
    var errorToThrow: Error?

    init(errorToThrow: Error? = nil) { self.errorToThrow = errorToThrow }

    var events: [Event] { lock.withLock { _events } }

    func inject(tty: String, text: String, stillSafe: @escaping @Sendable () async -> Bool) async throws {
        guard await stillSafe() else { throw TerminalError.blocked }
        lock.withLock { _events.append(.inject(tty: tty, text: text)) }
        if let e = lock.withLock({ errorToThrow }) { throw e }
    }

    func sendInterrupt(tty: String) async throws {
        lock.withLock { _events.append(.interrupt(tty: tty)) }
        if let e = lock.withLock({ errorToThrow }) { throw e }
    }

    func focus(tty: String) async throws {
        lock.withLock { _events.append(.focus(tty: tty)) }
        if let e = lock.withLock({ errorToThrow }) { throw e }
    }

    func open(dir: String) async throws {
        lock.withLock { _events.append(.open(dir: dir)) }
        if let e = lock.withLock({ errorToThrow }) { throw e }
    }
}

final class FakeSessionReader: SessionReading, @unchecked Sendable {
    private let lock = NSLock()
    private var sessions: [String: Session] = [:]
    private var externals: Set<String> = []

    init(sessions: [Session] = [], externalIds: Set<String> = []) {
        for s in sessions { self.sessions[s.id] = s }
        self.externals = externalIds
    }

    func set(_ s: Session) { lock.withLock { sessions[s.id] = s } }
    func session(id: String) async -> Session? { lock.withLock { sessions[id] } }
    func isExternal(id: String) async -> Bool { lock.withLock { externals.contains(id) } }
}

final class FakeSessionManager: SessionManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var _demoted: [String] = []
    var demoted: [String] { lock.withLock { _demoted } }

    func records() async -> [SessionRecord] { [] }
    func reap(sessionId: String, reason: String) async {}
    func demote(sessionId: String) async { lock.withLock { _demoted.append(sessionId) } }
}

/// Runs `body` while stepping a `ManualClock` whenever a sleeper is waiting. Bounded so broken tests fail fast.
func driveClock<T: Sendable>(
    _ clock: ManualClock,
    step: Duration = .milliseconds(500),
    _ body: @escaping @Sendable () async throws -> T
) async throws -> T {
    let task = Task { try await body() }
    let driver = Task {
        for _ in 0..<40 {
            if task.isCancelled { break }
            if clock.sleeperCount > 0 { clock.advance(by: step) }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }
    do {
        let result = try await task.value
        driver.cancel()
        return result
    } catch {
        driver.cancel()
        throw error
    }
}

/// Seeded PRNG (SplitMix64) for deterministic fuzz tests.
struct SeededRNG {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
    mutating func int(in range: Range<Int>) -> Int {
        Int(next() % UInt64(range.count)) + range.lowerBound
    }
}

/// Answers `true` the first `count` times it is asked, then `false`: a dialog that appears mid-injection.
final class SafeFor: @unchecked Sendable {
    private let lock = NSLock()
    private var left: Int
    init(_ count: Int) { left = count }
    func ask() -> Bool { lock.withLock { defer { left -= 1 }; return left > 0 } }
}

/// Tests that are not about the re-check inject with it always passing. Production callers must supply one.
extension TerminalDriving {
    func inject(tty: String, text: String) async throws { try await inject(tty: tty, text: text, stillSafe: { true }) }
}

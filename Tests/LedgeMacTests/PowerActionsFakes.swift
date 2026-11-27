import Foundation
import LedgeCore
@testable import LedgeMac

/// IOPMAssertion double: records reasons and releases, never talks to IOKit.
final class PowerActionsAssertionFake: AssertionProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _created: [String] = []
    private var _released: [AssertionHandle] = []
    private var _error: Error?
    private var next: UInt32 = 100

    var created: [String] { lock.withLock { _created } }
    var released: [AssertionHandle] { lock.withLock { _released } }
    var createError: Error? { get { lock.withLock { _error } } set { lock.withLock { _error = newValue } } }

    func create(reason: String) throws -> AssertionHandle {
        try lock.withLock {
            if let e = _error { throw e }
            _created.append(reason)
            next += 1
            return AssertionHandle(id: next)
        }
    }
    func release(_ h: AssertionHandle) { lock.withLock { _released.append(h) } }
}

/// Screen locker double: never calls the real lock symbol or sends a keystroke.
final class PowerActionsLockerFake: ScreenLocking, @unchecked Sendable {
    let method: LockMethod
    let isAvailable: Bool
    private let lock = NSLock()
    private var _locks = 0
    var error: Error?

    init(_ method: LockMethod, available: Bool = true, error: Error? = nil) {
        self.method = method; self.isAvailable = available; self.error = error
    }
    var locks: Int { lock.withLock { _locks } }
    func lock() async throws {
        lock.withLock { _locks += 1 }
        if let error { throw error }
    }
}

final class PowerActionsScriptFake: LockScriptRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _sources: [String] = []
    var sources: [String] { lock.withLock { _sources } }
    func run(_ source: String) throws { lock.withLock { _sources.append(source) } }
}

struct PowerActionsTestError: Error {}

struct PowerActionsHarness {
    let service: PowerActionsService
    let assertions: PowerActionsAssertionFake
    let runner: FakeCommandRunner
    let keepAwake: KeepAwakeState

    init(lockers: [ScreenLocking] = [], accessibility: Bool = true, runner: FakeCommandRunner = FakeCommandRunner()) {
        assertions = PowerActionsAssertionFake()
        self.runner = runner
        keepAwake = KeepAwakeState()
        service = PowerActionsService(assertions: assertions, lockers: lockers, accessibilityTrusted: { accessibility },
                                      runner: runner, keepAwake: keepAwake)
    }

    func call(_ action: String, _ json: String = "{}") async throws -> Data? {
        try await service.handle(action: action, params: Data(json.utf8))
    }
}

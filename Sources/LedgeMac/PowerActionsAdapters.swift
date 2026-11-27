import Foundation
import IOKit.pwr_mgt
import LedgeCore

// MARK: protocols

public struct AssertionHandle: Sendable, Hashable { public let id: UInt32; public init(id: UInt32) { self.id = id } }

public protocol AssertionProviding: Sendable {
    func create(reason: String) throws -> AssertionHandle
    func release(_ h: AssertionHandle)
}

public enum LockMethod: Sendable { case sacLockScreen, systemEvents }

public protocol ScreenLocking: Sendable {
    var method: LockMethod { get }
    var isAvailable: Bool { get }
    func lock() async throws
}

public protocol LockScriptRunning: Sendable { func run(_ source: String) throws }

// MARK: shared keep-awake state

/// Single source of truth for "keep awake", owned by `PowerActionsService` and mirrored by `DisplayService`
/// (the `display` slice has exactly one publisher). Each access to `changes` returns an independent stream.
public actor KeepAwakeState {
    public static let shared = KeepAwakeState()

    private var subscribers: [UUID: AsyncStream<Bool>.Continuation] = [:]
    public private(set) var on = false

    public init() {}

    public func set(_ on: Bool) {
        guard self.on != on else { return }
        self.on = on
        for c in subscribers.values { c.yield(on) }
    }

    public var changes: AsyncStream<Bool> {
        let id = UUID()
        let (stream, cont) = AsyncStream<Bool>.makeStream()
        subscribers[id] = cont
        cont.onTermination = { [weak self] _ in Task { await self?.remove(id) } }
        return stream
    }

    private func remove(_ id: UUID) { subscribers[id] = nil }
}

// MARK: real adapters

/// `IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep, …)`.
public struct IOKitAssertions: AssertionProviding {
    public init() {}

    public func create(reason: String) throws -> AssertionHandle {
        var id = IOPMAssertionID(0)
        let status = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                                                 IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
        guard status == kIOReturnSuccess else { throw LedgeError(code: .internal, message: "Could not create the power assertion") }
        return AssertionHandle(id: id)
    }

    public func release(_ h: AssertionHandle) { IOPMAssertionRelease(IOPMAssertionID(h.id)) }
}

/// Private `login.framework` `SACLockScreenImmediate` (P3: resolves; signature `int (*)(void)` assumed, not verified).
/// `init` only resolves the symbol: nothing is called until `lock()`, and `lock()` is reached only from `power.lock`.
public struct SacLocker: ScreenLocking {
    private typealias LockFn = @convention(c) () -> Int32
    private let lockFn: LockFn?

    public let method = LockMethod.sacLockScreen
    public var isAvailable: Bool { lockFn != nil }

    public init() {
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY) {
            lockFn = dlsym(handle, "SACLockScreenImmediate").map { unsafeBitCast($0, to: LockFn.self) }
        } else {
            lockFn = nil
        }
    }

    public func lock() async throws {
        guard let lockFn else { throw LedgeError(code: .unsupported, message: "Screen lock is not available") }
        guard lockFn() == 0 else { throw LedgeError(code: .internal, message: "The screen lock call failed") }
    }
}

/// Ctrl-Cmd-Q through System Events. Needs Accessibility plus an Automation grant for System Events, both
/// attributed to Ledge because the script runs in-process.
public struct SystemEventsLocker: ScreenLocking {
    static let source = """
    tell application "System Events" to keystroke "q" using {control down, command down}
    """
    public let method = LockMethod.systemEvents
    public var isAvailable: Bool { true }
    private let script: LockScriptRunning

    public init(script: LockScriptRunning) { self.script = script }

    public func lock() async throws {
        let script = self.script
        try await MainActor.run { try script.run(Self.source) }   // NSAppleScript belongs on the main thread
    }
}

public struct AppleScriptRunner: LockScriptRunning {
    public init() {}

    public func run(_ source: String) throws {
        guard let script = NSAppleScript(source: source) else { throw LedgeError(code: .internal, message: "Invalid script") }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
        if error != nil { throw LedgeError(code: .denied, message: "Automation for System Events was refused") }
    }
}

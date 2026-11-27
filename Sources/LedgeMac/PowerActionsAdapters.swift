import Foundation
import LedgeCore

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

/// Stub (RED step).
public actor KeepAwakeState {
    public static let shared = KeepAwakeState()
    public init() {}
    public private(set) var on = false
    public func set(_ on: Bool) {}
    public var changes: AsyncStream<Bool> { AsyncStream { $0.finish() } }
}

public struct SystemEventsLocker: ScreenLocking {
    public let method = LockMethod.systemEvents
    public var isAvailable: Bool { true }
    let script: LockScriptRunning
    public init(script: LockScriptRunning) { self.script = script }
    public func lock() async throws {}
}

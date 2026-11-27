import Foundation
import LedgeCore
import LedgeProto

/// Stub (RED step).
public final class PowerActionsService: LedgeService {
    public static let defaultLockOrder: [LockMethod] = [.sacLockScreen, .systemEvents]
    public let name = "power-actions"
    public init() {}
    public init(assertions: AssertionProviding, lockers: [ScreenLocking], accessibilityTrusted: @escaping @Sendable () -> Bool,
                runner: CommandRunning, keepAwake: KeepAwakeState) {}
    public func start(hub: Hub) async {}
    public func stop() async {}
    public func handle(action: String, params: Data) async throws -> Data? { nil }
}

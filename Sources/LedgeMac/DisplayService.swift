import Foundation
import LedgeCore
import LedgeProto

/// Stub (RED step).
public final class DisplayService: LedgeService {
    public let name = "display"
    public init() {}
    public init(brightness: BrightnessControlling, keepAwake: KeepAwakeState, clock: LedgeClock) {}
    public func start(hub: Hub) async {}
    public func stop() async {}
    public func handle(action: String, params: Data) async throws -> Data? { nil }
}

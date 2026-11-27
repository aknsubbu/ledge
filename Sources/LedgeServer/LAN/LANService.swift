import LedgeCore
import Foundation

/// Placeholder until L1: the LAN listener lifecycle (pairing, device store, PairedDeviceAuth) lands here.
public final class LANService: LedgeService {
    public let name = "lan"
    public init() {}
    public func start(hub: Hub) async {}
    public func stop() async {}
    public func handle(action: String, params: Data) async throws -> Data? { nil }
}

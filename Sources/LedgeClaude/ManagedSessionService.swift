import Foundation
import LedgeCore

/// Stub (T0.3): the owning task replaces the internals; the type name and `name` are fixed.
public final class ManagedSessionService: LedgeService {
    public let name = "managed-session"
    public init() {}
    public func start(hub: Hub) async {}
    public func stop() async {}
    public func handle(action: String, params: Data) async throws -> Data? { nil }
}

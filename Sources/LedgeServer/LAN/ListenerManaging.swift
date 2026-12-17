import Foundation

public protocol ListenerManaging: Sendable {
    @discardableResult
    func add(_ s: ListenerSpec) async throws -> Int
    func remove(_ id: String) async
    func closeStreams(where match: @Sendable (Principal) -> Bool) async
    func revokeStreams(deviceId: String) async
}

extension ListenerRegistry: ListenerManaging {}

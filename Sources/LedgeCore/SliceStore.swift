import Foundation
import LedgeProto

/// Type-erased slice envelope (`data` stays raw JSON). Owned by LedgeCore, see contracts/README decision 15.
public typealias AnySliceEnvelope = SliceEnvelope<JSONValue>

/// One change of one slice, as fanned out to subscribers (SSE routes).
public struct SliceUpdate: Sendable, Equatable {
    public let name: String
    public let envelope: AnySliceEnvelope
    public init(name: String, envelope: AnySliceEnvelope) {
        self.name = name
        self.envelope = envelope
    }
}

/// Latest envelope per slice name; `rev` counts publishes of that slice starting at 1.
struct SliceStore {
    private(set) var slices: [String: AnySliceEnvelope] = [:]

    mutating func put(_ name: String, status: SliceStatus, message: String?, updatedAt: Int, data: JSONValue?) -> AnySliceEnvelope {
        let rev = (slices[name]?.rev ?? 0) + 1
        let env = AnySliceEnvelope(rev: rev, status: status, message: message, updatedAt: updatedAt, data: data)
        slices[name] = env
        return env
    }
}

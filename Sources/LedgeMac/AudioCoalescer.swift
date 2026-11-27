import Foundation
import LedgeCore

/// Stub (RED step).
public final class WriteCoalescer<V: Sendable>: @unchecked Sendable {
    public init(minInterval: TimeInterval, clock: LedgeClock, write: @escaping @Sendable (V) async throws -> Void) {}
    public func submit(_ v: V) async {}
}

/// Clamps to 0...1; NaN (and infinities) are rejected with nil.
func clampUnit(_ v: Double) -> Double? { v }

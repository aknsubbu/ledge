import Darwin

/// Absolute point on the monotonic clock. Every wait in the shims is computed against one of these,
/// so per-call timeouts never add up (S5: `SO_RCVTIMEO` is per call and re-arms on every byte).
public struct Deadline: Sendable {
    public let at: UInt64

    public static func monotonicNow() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC) }

    public static func after(_ seconds: Double, from now: UInt64 = Deadline.monotonicNow()) -> Deadline {
        Deadline(at: now &+ UInt64(max(0, seconds) * 1e9))
    }

    public func earlier(_ other: Deadline) -> Deadline { at <= other.at ? self : other }

    public var remainingNs: UInt64 {
        let now = Deadline.monotonicNow()
        return at > now ? at - now : 0
    }
    public var isExpired: Bool { remainingNs == 0 }

    /// `poll` timeout in ms, rounded up so a wake-up never lands before the deadline.
    public var pollTimeoutMs: Int32 {
        let r = remainingNs
        if r == 0 { return 0 }
        return Int32(min((r + 999_999) / 1_000_000, 2_000_000_000))
    }
}

enum PollResult {
    case ready(Int16)   // revents
    case timeout
    case failed
}

/// `poll` on one fd until `deadline`; EINTR re-evaluates the remaining time.
func waitFor(fd: Int32, events: Int16, deadline: Deadline) -> PollResult {
    while true {
        var p = pollfd(fd: fd, events: events, revents: 0)
        let rc = poll(&p, 1, deadline.pollTimeoutMs)
        if rc > 0 { return .ready(p.revents) }
        if rc == 0 { if deadline.isExpired { return .timeout }; continue }
        if errno == EINTR { if deadline.isExpired { return .timeout }; continue }
        return .failed
    }
}

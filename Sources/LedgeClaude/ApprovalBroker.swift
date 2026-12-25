import Foundation
import LedgeCore
import LedgeProto

/// What the held `PermissionRequest` hook is answered with. Only an explicit allow decision ever produces `.allow`;
/// timeouts, cancellation, sweeps and shutdown yield `.none` (or `.deny` by policy), so a failure never allows (fail closed).
public enum ApprovalDecision: Sendable, Equatable {
    case allow
    case allowSession
    case allowedWithUpdates([JSONValue])
    case deny(message: String?)
    case none
}

public struct ApprovalPolicy: Sendable, Equatable {
    public var timeoutSec: Int
    public var onTimeout: String   // "fallthrough" | "deny"; anything else behaves as fallthrough
    public init(timeoutSec: Int, onTimeout: String) { self.timeoutSec = timeoutSec; self.onTimeout = onTimeout }
    public static let `default` = ApprovalPolicy(timeoutSec: 50, onTimeout: "fallthrough")
}

public actor ApprovalBroker {
    private struct Record {
        var approval: Approval
        var updates: [JSONValue]?
        var ts: Int
        var matchKey: Int?
        var onTimeout: String
        var continuation: AsyncStream<ApprovalDecision>.Continuation
        var timer: Task<Void, Never>?
    }

    private let clock: LedgeClock
    private var policy: @Sendable () async -> ApprovalPolicy
    private let lingerSec: Int
    private var changeHandler: (@Sendable () async -> Void)?
    private var records: [String: Record] = [:]
    private var isShutDown = false

    public init(clock: LedgeClock, policy: @escaping @Sendable () async -> ApprovalPolicy, lingerSec: Int = 5) {
        self.clock = clock; self.policy = policy; self.lingerSec = lingerSec
    }

    public func setPolicy(_ p: @escaping @Sendable () async -> ApprovalPolicy) { policy = p }
    public func setChangeHandler(_ h: (@Sendable () async -> Void)?) { changeHandler = h }

    /// The policy is read now: a later settings change never moves an existing deadline.
    public func create(sessionId: String, tool: String, summary: String, detail: String?, cwd: String,
                       ts: Int = 0, matchKey: Int? = nil, agent: AgentKind? = nil,
                       note: String? = nil, changes: [ApprovalChange]? = nil,
                       suggestions: JSONValue? = nil) async -> (Approval, AsyncStream<ApprovalDecision>) {
        let p = await policy()
        let timeout = max(1, min(p.timeoutSec, 600))
        let created = Int(clock.now().timeIntervalSince1970)
        let (stream, cont) = AsyncStream<ApprovalDecision>.makeStream(bufferingPolicy: .unbounded)
        let offer = agent == nil ? SessionOffer(suggestions) : nil
        var approval = Approval(id: UUID().uuidString, sessionId: sessionId, tool: tool, summary: summary, detail: detail, cwd: cwd,
                                createdAt: created, deadlineAt: created + timeout, state: .pending, agent: agent,
                                note: note, changes: changes, sessionScope: offer?.lines)
        if isShutDown {
            approval.state = .expired
            cont.finish()
            return (approval, stream)
        }
        if agent == nil {
            for id in pendingIds(sessionId, agent: nil) { finish(id, .resolvedElsewhere, reply: .none) }
        }
        let id = approval.id
        let timer = Task { [clock] in
            do { try await clock.sleep(for: .seconds(timeout)) } catch { return }
            await self.expire(id)
        }
        records[id] = Record(approval: approval, updates: offer?.updates, ts: ts, matchKey: matchKey, onTimeout: p.onTimeout, continuation: cont, timer: timer)
        await notify()
        return (approval, stream)
    }

    /// Unknown or non-pending ids are `invalidState`: a stale click can never
    /// reach a newer request, because ids are never reused.
    @discardableResult
    public func decide(id: String, _ decision: ApprovalDecision) throws -> Approval {
        guard var r = records[id], r.approval.state == .pending else {
            throw LedgeError(code: .invalidState, message: "approval is not pending")
        }
        let state: ApprovalState
        var reply = decision
        switch decision {
        case .allow: state = .allowed
        case .allowSession:
            guard let updates = r.updates else {
                throw LedgeError(code: .badRequest, message: "not offered for this request")
            }
            reply = .allowedWithUpdates(updates)
            state = .allowed
        case .deny: state = .denied
        case .none, .allowedWithUpdates: throw LedgeError(code: .badRequest, message: "invalid decision")
        }
        r.approval.state = state
        records[id] = r
        finish(id, state, reply: reply)
        return r.approval
    }

    /// Releases a held request without a decision. Returns the approval if it was still pending.
    @discardableResult
    public func resolveHeld(id: String, as state: ApprovalState) -> Approval? {
        guard let r = records[id], r.approval.state == .pending else { return nil }
        finish(id, state, reply: .none)
        return records[id]?.approval
    }

    /// Resolves pending approvals of a session as `resolvedElsewhere`. `eventTs` limits it to approvals created before
    /// that event; `matchKey` to the same tool call. Returns how many were resolved.
    @discardableResult
    public func sweep(sessionId: String, eventTs: Int?, matchKey: Int?, agent: AgentKind? = nil) -> Int {
        let ids = pendingIds(sessionId, agent: agent).filter { id in
            guard let r = records[id] else { return false }
            if let eventTs, eventTs <= r.ts { return false }
            if let matchKey, r.matchKey != matchKey { return false }
            return true
        }
        for id in ids { finish(id, .resolvedElsewhere, reply: .none) }
        return ids.count
    }

    public func pendingCount(sessionId: String, agent: AgentKind? = nil) -> Int { pendingIds(sessionId, agent: agent).count }

    public func approvals() -> [Approval] {
        records.values.map(\.approval).sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    /// Releases every held request with no decision (called before the ingest server stops).
    public func shutdown() {
        isShutDown = true
        for id in records.keys where records[id]?.approval.state == .pending { finish(id, .expired, reply: .none) }
    }

    // MARK: private

    private func pendingIds(_ sessionId: String, agent: AgentKind?) -> [String] {
        records.values.map(\.approval).filter { $0.sessionId == sessionId && $0.agent == agent && $0.state == .pending }.map(\.id)
    }

    private func expire(_ id: String) {
        guard let r = records[id], r.approval.state == .pending else { return }
        finish(id, .expired, reply: r.onTimeout == "deny" ? .deny(message: "Ledge approval timed out") : .none)
    }

    /// Records the final state, answers the held stream exactly once, and arms the linger timer.
    private func finish(_ id: String, _ state: ApprovalState, reply: ApprovalDecision) {
        guard var r = records[id] else { return }
        r.updates = nil
        r.timer?.cancel()
        r.approval.state = state
        r.continuation.yield(reply)
        r.continuation.finish()
        r.timer = Task { [clock, lingerSec] in
            do { try await clock.sleep(for: .seconds(lingerSec)) } catch { return }
            await self.drop(id)
        }
        records[id] = r
        Task { await self.notify() }
    }

    private func drop(_ id: String) async {
        records[id] = nil
        await notify()
    }

    private func notify() async { await changeHandler?() }
}

import Foundation
import LedgeCore
import LedgeProto

// Cross-service contracts of the Claude module (index 3.7). C2 owns this file; C3-C7 only consume it.

public protocol StatuslineSink: Sendable { func statusline(_ ingest: StatuslineIngest) async }

public struct MetricsUpdate: Sendable, Equatable {
    public var sessionId: String
    public var cwd: String?, claudePid: Int?, tty: String?
    public var contextPct: Double?, tokensIn: Int?, tokensOut: Int?, costUsd: Double?
    public var linesAdded: Int?, linesRemoved: Int?
    public var model: String?, permissionMode: String?
    public var ts: Int
    public init(sessionId: String, cwd: String? = nil, claudePid: Int? = nil, tty: String? = nil, contextPct: Double? = nil,
                tokensIn: Int? = nil, tokensOut: Int? = nil, costUsd: Double? = nil, linesAdded: Int? = nil,
                linesRemoved: Int? = nil, model: String? = nil, permissionMode: String? = nil, ts: Int) {
        self.sessionId = sessionId; self.cwd = cwd; self.claudePid = claudePid; self.tty = tty; self.contextPct = contextPct
        self.tokensIn = tokensIn; self.tokensOut = tokensOut; self.costUsd = costUsd; self.linesAdded = linesAdded
        self.linesRemoved = linesRemoved; self.model = model; self.permissionMode = permissionMode; self.ts = ts
    }
}

/// nil fields leave the previous value; an unknown session is created `idle`.
public protocol SessionMetricsUpdating: Sendable { func update(_ u: MetricsUpdate) async }

public protocol SessionReading: Sendable {
    func session(id: String) async -> Session?
    func isExternal(id: String) async -> Bool
}

public struct SessionRecord: Sendable, Equatable {
    public var id: String
    public var pid: Int?
    public var lastEventAt: Int
    public var status: SessionStatus
    public var hasPendingApproval: Bool
    public init(id: String, pid: Int?, lastEventAt: Int, status: SessionStatus, hasPendingApproval: Bool) {
        self.id = id; self.pid = pid; self.lastEventAt = lastEventAt; self.status = status; self.hasPendingApproval = hasPendingApproval
    }
}

/// For the reaper (C6). Excludes external sessions.
public protocol SessionManaging: Sendable {
    func records() async -> [SessionRecord]
    func reap(sessionId: String, reason: String) async
    func demote(sessionId: String) async
}

/// For managed sessions (C7); replaced wholesale per call, never reaped.
public protocol ExternalSessionSink: Sendable { func setExternalSessions(_ sessions: [Session]) async }

/// Set by the terminal service (C5); a change republishes `canInject`.
public protocol TerminalCapabilities: Sendable { func canInject(terminal: TerminalKind, tty: String?) -> Bool }

/// The rendezvous of the Claude services. `Composition` only calls `init()`, so every service binds to `ClaudeShared.shared`;
/// tests build their own instance (fakes, `ManualClock`) and pass it in, or call `install(_:)`.
public final class ClaudeShared: @unchecked Sendable {
    private static let currentLock = NSLock()
    nonisolated(unsafe) private static var current = ClaudeShared()
    public static var shared: ClaudeShared { currentLock.withLock { current } }
    public static func install(_ s: ClaudeShared) { currentLock.withLock { current = s } }

    public let broker: ApprovalBroker
    public let registry: SessionRegistry
    let logger: LedgeLogging

    private let lock = NSLock()
    private var _statuslineSink: StatuslineSink?
    private var _terminalCapabilities: TerminalCapabilities?

    public init(clock: LedgeClock = SystemClock(), logger: LedgeLogging = StderrLogger(minimum: .warn),
                git: GitRootResolving = GitRootResolver(),
                policy: @escaping @Sendable () async -> ApprovalPolicy = { .default }) {
        self.logger = logger
        let broker = ApprovalBroker(clock: clock, policy: policy)
        self.broker = broker
        let weakSelf = WeakBox<ClaudeShared>()
        let registry = SessionRegistry(clock: clock, broker: broker, git: git, logger: logger,
                                       capabilities: { weakSelf.value?.terminalCapabilities })
        self.registry = registry
        weakSelf.value = self
        Task { await broker.setChangeHandler { await registry.markDirty() } }
    }

    /// C3 sets this in its `start`.
    public var statuslineSink: StatuslineSink? {
        get { lock.withLock { _statuslineSink } }
        set { lock.withLock { _statuslineSink = newValue } }
    }
    public var terminalCapabilities: TerminalCapabilities? {
        get { lock.withLock { _terminalCapabilities } }
        set {
            lock.withLock { _terminalCapabilities = newValue }
            let registry = registry
            Task { await registry.markDirty() }
        }
    }

    /// Publishes the `claude` slice to `hub` and reads the approval policy from its settings.
    public func attach(hub: Hub) async {
        await broker.setPolicy {
            let s = await hub.settings()
            return ApprovalPolicy(timeoutSec: s.approvalTimeoutSec, onTimeout: s.onApprovalTimeout.rawValue)
        }
        await registry.setPublisher { slice in await hub.publish("claude", status: .ok, message: nil, data: slice) }
    }
}

final class WeakBox<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
    init(_ v: T? = nil) { value = v }
}

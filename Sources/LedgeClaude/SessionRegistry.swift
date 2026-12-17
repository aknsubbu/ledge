import Foundation
import LedgeCore
import LedgeProto

enum TTY {
    /// Shims report `/dev/ttysNNN`, contract fixtures show `ttysNNN`; everything is stored as `/dev/ttysNNN`, anything else as nil.
    static func normalise(_ raw: String?) -> String? {
        guard var s = raw?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if s.hasPrefix("ttys") { s = "/dev/" + s }
        guard s.hasPrefix("/dev/ttys") else { return nil }
        let digits = s.dropFirst("/dev/ttys".count)
        return !digits.isEmpty && digits.allSatisfy({ $0.isASCII && $0.isNumber }) ? s : nil
    }
}

public struct HeldApproval: Sendable {
    public let id: String
    public let stream: AsyncStream<ApprovalDecision>
}

/// Sessions plus the `claude` slice. Mutations mark the slice dirty; publishing is coalesced (one run-loop turn).
public actor SessionRegistry: SessionMetricsUpdating, SessionReading, SessionManaging, ExternalSessionSink {
    private struct Entry { var session: Session; var lastTs: Int }

    private let clock: LedgeClock
    private let broker: ApprovalBroker
    private let git: GitRootResolving
    private let logger: LedgeLogging
    private let capabilities: @Sendable () -> TerminalCapabilities?
    private var publisher: (@Sendable (ClaudeSlice) async -> Void)?
    // The socket handler and the service started by Composition share this registry.
    private var watcher: @Sendable () async -> Bool = { false }
    private var sessions: [String: Entry] = [:]
    private var externals: [Session] = []
    private var dirty = false
    private var flushScheduled = false
    private var flushing = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(clock: LedgeClock, broker: ApprovalBroker, git: GitRootResolving, logger: LedgeLogging,
                capabilities: @escaping @Sendable () -> TerminalCapabilities? = { nil }) {
        self.clock = clock; self.broker = broker; self.git = git; self.logger = logger; self.capabilities = capabilities
    }

    public func setPublisher(_ p: @escaping @Sendable (ClaudeSlice) async -> Void) async {
        publisher = p
        dirty = true
        await flush()
    }

    public func markDirty() {
        dirty = true
        guard !flushScheduled else { return }
        flushScheduled = true
        Task { await self.scheduledFlush() }
    }
    private func scheduledFlush() async { flushScheduled = false; await flush() }

    /// Publishes pending changes and returns once they are visible. Publishes are serialised: a caller that arrives while
    /// one is in flight waits, and the running loop keeps going until nothing is dirty.
    public func flush() async {
        guard publisher != nil else { return }
        if flushing {
            await withCheckedContinuation { waiters.append($0) }
            return
        }
        flushing = true
        while dirty, let publisher {
            dirty = false
            await publisher(await buildSlice())
        }
        flushing = false
        let w = waiters
        waiters = []
        for c in w { c.resume() }
    }

    // MARK: hooks

    func setWatcher(_ watcher: @escaping @Sendable () async -> Bool) { self.watcher = watcher }
    func isWatched() async -> Bool { await watcher() }

    func hold(_ request: AgentRequest) async -> HeldApproval? {
        guard let detail = request.detail else { return nil }
        let (approval, stream) = await broker.create(sessionId: "\(request.agent.rawValue):\(request.sessionId)",
                                                     tool: request.tool, summary: request.summary, detail: detail,
                                                     cwd: request.cwd, agent: request.agent)
        guard approval.state == .pending else { return nil }
        markDirty()
        return HeldApproval(id: approval.id, stream: stream)
    }

    /// Applies a hook event. For a `PermissionRequest` returns the held approval the caller must wait on
    /// (nil for every other event, a missing session id, or after shutdown: reply `none`).
    public func ingest(_ i: HookIngest) async -> HeldApproval? {
        guard let ev = ClaudeEvent(i) else { return nil }
        let now = Int(clock.now().timeIntervalSince1970)
        let id = ev.sessionId
        let entry = sessions[id]
        let state = entry.map { SessionState(status: $0.session.status, activity: $0.session.activity, lastTs: $0.lastTs) }

        let pendingBefore = await broker.pendingCount(sessionId: id)
        var t = StatusMachine.reduce(session: state, event: ev, ts: i.ts, hasPending: pendingBefore > 0)
        switch t.approval {
        case .resolveAll: await broker.sweep(sessionId: id, eventTs: ev.kind == .sessionEnd ? nil : i.ts, matchKey: nil)
        case .sweepLater: await broker.sweep(sessionId: id, eventTs: i.ts, matchKey: nil)
        case .resolveMatching: if let k = ev.matchKey { await broker.sweep(sessionId: id, eventTs: i.ts, matchKey: k) }
        case .create, .none: break
        }
        let pendingAfter = await broker.pendingCount(sessionId: id)
        if pendingAfter != pendingBefore { t = StatusMachine.reduce(session: state, event: ev, ts: i.ts, hasPending: pendingAfter > 0) }

        switch t.change {
        case .remove: sessions[id] = nil
        case .ignored: break
        case .upsert(let s):
            var e = entry ?? newEntry(ev, i, now)
            e.session.status = s.status
            e.session.activity = s.activity
            e.lastTs = s.lastTs
            e.session.lastEventAt = now
            if let pid = i.claudePid { e.session.pid = pid }
            if let tty = TTY.normalise(i.tty) { e.session.tty = tty }
            if i.termProgram != nil || i.tmux != nil { e.session.terminal = Self.terminal(i.termProgram, i.tmux) }
            if let m = ev.permissionMode { e.session.permissionMode = m }
            if let m = ev.model { e.session.model = m }
            if entry != nil, ev.kind == .stop || ev.kind == .userPromptSubmit, let cwd = ev.cwd, let g = git.resolve(cwd: cwd) {
                e.session.branch = g.branch.map(ToolSummarizer.sanitize)
            }
            sessions[id] = e
        }

        var held: HeldApproval?
        if t.approval == .create {
            let tool = ev.tool ?? "Tool"
            let cwd = ev.cwd ?? sessions[id]?.session.cwd ?? ""
            let (summary, detail) = ToolSummarizer.summarize(tool: tool, input: ev.toolInput, cwd: cwd)
            let bytes = (ev.toolInput.flatMap { try? JSONEncoder().encode($0).count }) ?? 0
            logger.log(.info, "approval requested tool=\(tool) bytes=\(bytes)")
            let (a, stream) = await broker.create(sessionId: id, tool: ToolSummarizer.sanitize(tool), summary: summary,
                                                  detail: detail, cwd: ToolSummarizer.sanitize(cwd),
                                                  ts: i.ts, matchKey: ev.matchKey)
            if a.state == .pending { held = HeldApproval(id: a.id, stream: stream) }
        }
        markDirty()
        return held
    }

    private func newEntry(_ ev: ClaudeEvent, _ i: HookIngest, _ now: Int) -> Entry {
        makeEntry(id: ev.sessionId, cwd: ev.cwd ?? "", pid: i.claudePid, tty: i.tty, terminal: Self.terminal(i.termProgram, i.tmux), now: now)
    }

    private func makeEntry(id: String, cwd: String, pid: Int?, tty: String?, terminal: TerminalKind, now: Int) -> Entry {
        let g = git.resolve(cwd: cwd)
        let project = g.map { ($0.root as NSString).lastPathComponent } ?? (cwd as NSString).lastPathComponent
        let session = Session(id: id, pid: pid, tty: TTY.normalise(tty), terminal: terminal, canInject: false, cwd: cwd,
                              project: ToolSummarizer.sanitize(project), branch: g?.branch.map(ToolSummarizer.sanitize), startedAt: now, lastEventAt: now, status: .idle, activity: "")
        return Entry(session: session, lastTs: 0)
    }

    static func terminal(_ termProgram: String?, _ tmux: Bool?) -> TerminalKind {
        if tmux == true { return .tmux }
        switch termProgram {
        case "Apple_Terminal": return .terminalApp
        case "iTerm.app": return .iterm
        case "vscode": return .vscode
        case "tmux": return .tmux
        default: return .unknown
        }
    }

    // MARK: decisions

    /// `claude.decide`. `interrupt` (deny only) leaves the session `idle`: no `Stop` fires after an interrupt (S1).
    public func decide(approvalId: String, _ decision: ApprovalDecision, interrupt: Bool) async throws {
        let a = try await broker.decide(id: approvalId, decision)
        if a.agent == nil, await broker.pendingCount(sessionId: a.sessionId) == 0, var e = sessions[a.sessionId] {
            e.session.status = interrupt ? .idle : .working
            sessions[a.sessionId] = e
        }
        markDirty()
    }

    /// The shim went away while its approval was held (shim killed, hook timeout): release it; the session is no longer blocked on us.
    public func heldCancelled(approvalId: String) async {
        guard let a = await broker.resolveHeld(id: approvalId, as: .resolvedElsewhere) else { return }
        if a.agent == nil, await broker.pendingCount(sessionId: a.sessionId) == 0, var e = sessions[a.sessionId], e.session.status == .needsYou {
            e.session.status = .working
            sessions[a.sessionId] = e
        }
        markDirty()
    }

    public func shutdown() async {
        await broker.shutdown()
        markDirty()
    }

    // MARK: SessionMetricsUpdating / SessionReading / SessionManaging / ExternalSessionSink

    public func update(_ u: MetricsUpdate) async {
        let now = Int(clock.now().timeIntervalSince1970)
        var e = sessions[u.sessionId] ?? makeEntry(id: u.sessionId, cwd: u.cwd ?? "", pid: u.claudePid, tty: u.tty, terminal: .unknown, now: now)
        let before = e.session
        if let v = u.claudePid { e.session.pid = v }
        if let v = TTY.normalise(u.tty) { e.session.tty = v }
        if let v = u.contextPct { e.session.contextPct = v }
        if let v = u.tokensIn { e.session.tokensIn = v }
        if let v = u.tokensOut { e.session.tokensOut = v }
        if let v = u.costUsd { e.session.costUsd = v }
        if let v = u.linesAdded { e.session.linesAdded = v }
        if let v = u.linesRemoved { e.session.linesRemoved = v }
        if let v = u.model { e.session.model = v }
        if let v = u.permissionMode { e.session.permissionMode = v }
        if sessions[u.sessionId] == nil || e.session != before {
            sessions[u.sessionId] = e
            markDirty()
        }
    }

    public func session(id: String) async -> Session? {
        if let x = externals.first(where: { $0.id == id }) { return x }
        return sessions[id].map(withCapabilities)
    }

    public func isExternal(id: String) async -> Bool { externals.contains { $0.id == id } }

    public func records() async -> [SessionRecord] {
        var out: [SessionRecord] = []
        for (id, e) in sessions where !externals.contains(where: { $0.id == id }) {
            out.append(SessionRecord(id: id, pid: e.session.pid, lastEventAt: e.session.lastEventAt, status: e.session.status,
                                     hasPendingApproval: await broker.pendingCount(sessionId: id) > 0))
        }
        return out.sorted { $0.id < $1.id }
    }

    public func reap(sessionId: String, reason: String) async {
        await broker.sweep(sessionId: sessionId, eventTs: nil, matchKey: nil)
        sessions[sessionId] = nil
        logger.log(.info, "session reaped reason=\(reason)")
        markDirty()
    }

    public func demote(sessionId: String) async {
        guard var e = sessions[sessionId], await broker.pendingCount(sessionId: sessionId) == 0 else { return }
        e.session.status = .idle
        sessions[sessionId] = e
        markDirty()
    }

    public func setExternalSessions(_ s: [Session]) async {
        externals = s
        markDirty()
    }

    // MARK: slice

    private func withCapabilities(_ e: Entry) -> Session {
        var s = e.session
        s.canInject = capabilities()?.canInject(terminal: s.terminal, tty: s.tty) ?? false
        return s
    }

    private func buildSlice() async -> ClaudeSlice {
        let external = Set(externals.map(\.id))
        let all = sessions.values.filter { !external.contains($0.session.id) }.map(withCapabilities) + externals
        let rank: [SessionStatus: Int] = [.needsYou: 0, .working: 1, .done: 2, .idle: 3]
        let sorted = all.sorted {
            if rank[$0.status]! != rank[$1.status]! { return rank[$0.status]! < rank[$1.status]! }
            if $0.lastEventAt != $1.lastEventAt { return $0.lastEventAt > $1.lastEventAt }
            return $0.id < $1.id
        }
        return ClaudeSlice(sessions: sorted, approvals: await broker.approvals())
    }
}

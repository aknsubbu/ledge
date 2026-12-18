import Foundation
import LedgeCore
import LedgeProto

/// Ingest handlers (`hook`/`statusline` match `LedgeServer.IngestHandling`; LedgeClaude does not depend on LedgeServer,
/// so the composition root adds the conformance) and the `claude.decide` action.
public final class ClaudeService: LedgeService, @unchecked Sendable {
    public let name = "claude"
    private let shared: ClaudeShared
    private let windowVisible: @Sendable () async -> Bool

    public init(shared: ClaudeShared = .shared, windowVisible: @escaping @Sendable () async -> Bool = { false }) {
        self.shared = shared
        self.windowVisible = windowVisible
    }

    public func start(hub: Hub) async {
        let windowVisible = windowVisible
        // Someone can answer only while the Mac window is showing or a paired device is connected.
        await shared.registry.setWatcher {
            if await windowVisible() { return true }
            return await hub.remoteClients > 0
        }
        await shared.attach(hub: hub)
    }

    /// Runs before the ingest server stops (AppDelegate stops services first): every held PermissionRequest is released
    /// with no decision so server shutdown never waits for `approvalTimeoutSec`.
    public func stop() async { await shared.registry.shutdown() }

    public func handle(action: String, params: Data) async throws -> Data? {
        guard action == "claude.decide" else { return nil }
        guard let p = try? JSONDecoder().decode(ClaudeDecideParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
        try await shared.registry.decide(approvalId: p.approvalId, p.decision == .allow ? .allow : .deny(message: nil), interrupt: false)
        return Data("{}".utf8)
    }

    public func hook(_ ingest: HookIngest) async -> HookReply {
        let registry = shared.registry
        let pending: HeldApproval?
        if let agent = ingest.agent, agent != .claude, agent != .codex {
            if !(await registry.isWatched()) { return HookReply(decision: .none) }
            pending = await registry.hold(AgentRequest(ingest, agent: agent))
        } else {
            pending = await registry.ingest(ingest)
        }
        guard let held = pending else { return HookReply(decision: .none) }
        // The ingest server cancels this task when the shim disconnects; the approval is then released within ms.
        return await withTaskCancellationHandler {
            for await decision in held.stream {
                switch decision {
                case .allow: return HookReply(decision: .allow)
                case .deny(let message): return HookReply(decision: .deny, message: message)
                case .none: return HookReply(decision: .none)
                }
            }
            return HookReply(decision: .none)
        } onCancel: {
            Task { await registry.heldCancelled(approvalId: held.id) }
        }
    }

    public func statusline(_ ingest: StatuslineIngest) async {
        await shared.statuslineSink?.statusline(ingest)
    }
}

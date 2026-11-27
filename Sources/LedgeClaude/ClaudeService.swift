import Foundation
import LedgeCore
import LedgeProto

/// Ingest handlers (`hook`/`statusline` match `LedgeServer.IngestHandling`; LedgeClaude does not depend on LedgeServer,
/// so the composition root adds the conformance) and the `claude.decide` action.
public final class ClaudeService: LedgeService, @unchecked Sendable {
    public let name = "claude"
    private let shared: ClaudeShared

    public init(shared: ClaudeShared = .shared) { self.shared = shared }

    public func start(hub: Hub) async { await shared.attach(hub: hub) }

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
        guard ingest.event == "PermissionRequest" else {
            _ = await registry.ingest(ingest)
            return HookReply(decision: .none)
        }
        guard let held = await registry.ingest(ingest) else { return HookReply(decision: .none) }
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

import Foundation
import LedgeProto

/// Receives what the shims post over the Unix socket. C2 provides the real implementation.
///
/// `hook` for a non-decision event must return promptly (the shim only waits ~20 ms for the 204).
/// For `PermissionRequest` it may suspend until a decision exists; the server cancels the task when the shim
/// disconnects, so a cancelled `hook` should resolve its pending approval and return `.none`.
public protocol IngestHandling: Sendable {
    func hook(_ ingest: HookIngest) async -> HookReply
    func statusline(_ ingest: StatuslineIngest) async
}

/// Default until C2 lands: every hook falls through to Claude's own prompt.
public struct NullIngestHandler: IngestHandling {
    public init() {}
    public func hook(_ ingest: HookIngest) async -> HookReply { HookReply(decision: .none) }
    public func statusline(_ ingest: StatuslineIngest) async {}
}

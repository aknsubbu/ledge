import LedgeClaude
import LedgeServer

extension ClaudeService: IngestHandling {}

/// The socket handler and the registered services must see the same Claude session and approval state.
struct ClaudeIngest {
    let shared: ClaudeShared
    let handler: any IngestHandling

    init(shared: ClaudeShared = .shared) {
        self.shared = shared
        handler = ClaudeService(shared: shared)
    }
}

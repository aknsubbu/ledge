import Foundation
import Network

public protocol PathMonitoring: Sendable {
    func changes() -> AsyncStream<Void>
}

/// Bridges `NWPathMonitor` updates into an `AsyncStream<Void>` so `LANService` can re-reconcile bindings.
public final class NWPathMonitorAdapter: PathMonitoring, @unchecked Sendable {
    private let queue = DispatchQueue(label: "ledge.lan.path-monitor")

    public init() {}

    public func changes() -> AsyncStream<Void> {
        AsyncStream { cont in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { _ in
                cont.yield(())
            }
            cont.onTermination = { _ in
                monitor.cancel()
            }
            monitor.start(queue: queue)
        }
    }
}

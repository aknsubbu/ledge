import Foundation
import LedgeCore
import LedgeProto

/// Publishes the read-only `camera` slice (`{inUse}`) using CoreMediaIO property queries/listeners.
/// Never calls any `AVCaptureDevice` authorization API.
public final class CameraService: LedgeService {
    public let name = "camera"
    private let engine: CameraEngine

    public convenience init() {
        self.init(monitor: CoreMediaIOCameraMonitor())
    }

    public init(monitor: CameraMonitoring) {
        self.engine = CameraEngine(monitor: monitor)
    }

    public func start(hub: Hub) async { await engine.start(hub: hub) }
    public func stop() async { await engine.stop() }
    public func handle(action: String, params: Data) async throws -> Data? { nil }
}

private actor CameraEngine {
    private let monitor: CameraMonitoring
    private var hub: Hub?
    private var listenerTask: Task<Void, Never>?
    private var running = false

    init(monitor: CameraMonitoring) {
        self.monitor = monitor
    }

    func start(hub: Hub) async {
        guard !running else { return }
        running = true
        self.hub = hub
        await hub.publish("camera", status: .loading, message: nil, data: Optional<CameraSlice>.none)
        await publishState()

        let monitor = self.monitor
        listenerTask = Task { [weak self] in
            for await _ in monitor.changes {
                await self?.publishState()
            }
        }
    }

    func stop() {
        running = false
        listenerTask?.cancel()
        listenerTask = nil
    }

    private func publishState() async {
        guard running, let hub else { return }
        let ids = monitor.deviceIDs()
        guard !ids.isEmpty else {
            await hub.publish("camera", status: .unavailable, message: "No camera found", data: Optional<CameraSlice>.none)
            return
        }
        let inUse = ids.contains { monitor.isRunningSomewhere($0) }
        await hub.publish("camera", status: .ok, message: nil, data: CameraSlice(inUse: inUse))
    }
}

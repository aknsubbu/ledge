import Foundation
import LedgeCore
import LedgeProto
import LedgeServer

actor AppInfoService: LedgeService {
    let name = "app-info"

    private let version: String
    private let port: Int
    private let displayName: String
    private let clock: any LedgeClock
    private let agentConnections: (@Sendable () async -> [String: Bool])?
    private var watch: Task<Void, Never>?

    init(
        version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
        port: Int = ServerConfig.fromEnvironment().port,
        displayName: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Ledge",
        clock: any LedgeClock = SystemClock(),
        agentConnections: (@Sendable () async -> [String: Bool])? = nil
    ) {
        self.version = version
        self.port = port
        self.displayName = displayName
        self.clock = clock
        self.agentConnections = agentConnections
    }

    func start(hub: Hub) async {
        guard watch == nil else { return }
        watch = Task { [version, port, displayName, clock, agentConnections] in
            var previous: AppInfoSlice?
            while !Task.isCancelled {
                let count = await hub.connectedClients
                var info = AppInfoSlice(version: version, port: port, displayName: displayName, connectedClients: count)
                info.connectedDevices = await hub.connectedDevices
                // remoteClients counts only devices that can answer an approval. View-only
                // devices and snapshot-only clients need the same connection indicators.
                if await hub.settings().ui.mode != .window {
                    info.agentConnections = await agentConnections?()
                }
                if previous != info {
                    await hub.publish("appinfo", status: .ok, message: nil, data: info)
                    previous = info
                }
                do { try await clock.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    func stop() async {
        watch?.cancel()
        watch = nil
    }

    func handle(action: String, params: Data) async throws -> Data? { nil }
}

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
    private var watch: Task<Void, Never>?

    init(
        version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
        port: Int = ServerConfig.fromEnvironment().port,
        displayName: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Ledge",
        clock: any LedgeClock = SystemClock()
    ) {
        self.version = version
        self.port = port
        self.displayName = displayName
        self.clock = clock
    }

    func start(hub: Hub) async {
        guard watch == nil else { return }
        watch = Task { [version, port, displayName, clock] in
            var previous: Int?
            while !Task.isCancelled {
                let count = await hub.connectedClients
                if previous != count {
                    let info = AppInfoSlice(version: version, port: port, displayName: displayName, connectedClients: count)
                    await hub.publish("appinfo", status: .ok, message: nil, data: info)
                    previous = count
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

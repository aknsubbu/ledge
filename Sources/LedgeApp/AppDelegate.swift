import AppKit
import LedgeCore
import LedgeServer

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let hub: Hub
    private let server: LedgeServer
    private let services: [LedgeService]
    private let logger: LedgeLogging
    private var window: WebWindow?

    init(hub: Hub, server: LedgeServer, services: [LedgeService], logger: LedgeLogging) {
        self.hub = hub
        self.server = server
        self.services = services
        self.logger = logger
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            // Hub -> services -> servers -> window (T0.3 step 4).
            await hub.setServices(services)
            for service in services { await service.start(hub: hub) }
            do {
                try await server.start()
            } catch {
                logger.log(.error, "cannot start servers: \(error)")
                exit(1)
            }
            // The UI trades the fragment token for the cookie via POST /api/session, then strips the fragment.
            guard let url = URL(string: "http://127.0.0.1:\(server.port)/#token=\(server.token)") else { exit(1) }
            let window = WebWindow(url: url)
            self.window = window
            window.show()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            for service in services.reversed() { await service.stop() }
            await server.stop()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

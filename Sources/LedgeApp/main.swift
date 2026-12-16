import AppKit
import Foundation
import LedgeCore
import LedgeServer

// Composition root: Hub -> services -> servers -> window. Environment overrides for tests and dev runs:
// LEDGE_HOME (all on-disk state), LEDGE_UI_DIR (built UI), LEDGE_PORT (loopback UI port, default 47821).
let logger = StderrLogger()
let paths = Paths.fromEnvironment()
if let status = CLI.run(arguments: Array(CommandLine.arguments.dropFirst()), paths: paths) {
    exit(status)
}
let bundledUI = Bundle.main.resourceURL?.appendingPathComponent("ui", isDirectory: true)
let serverConfig = ServerConfig.fromEnvironment(bundledUI: bundledUI)
let hub = Hub(paths: paths, logger: logger)

let claude = ClaudeIngest()
let server: LedgeServer
do {
    server = try LedgeServer(hub: hub, config: serverConfig, ingestHandler: claude.handler, logger: logger)
    // A second instance, or a socket path that is too long, must fail here with a clear message and a non-zero exit.
    try server.acquire()
} catch let error as IngestError {
    logger.log(.error, "\(error)")
    exit(error.exitCode)
} catch {
    logger.log(.error, "cannot start: \(error)")
    exit(1)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let services = Composition.makeServices(adapters: .init(claudeShared: claude.shared, loopbackPort: serverConfig.port, listeners: server.registry))
    if ProcessInfo.processInfo.environment["LEDGE_NO_WINDOW"] == "1" {
        app.setActivationPolicy(.prohibited)
        let startup = Task { @MainActor in
            await hub.setServices(services)
            for service in services {
                if Task.isCancelled { return }
                await service.start(hub: hub)
            }
            if Task.isCancelled { return }
            do {
                try await server.start()
            } catch {
                logger.log(.error, "cannot start servers: \(error)")
                exit(1)
            }
        }
        // Give the verification harness a graceful shutdown for providers with child processes.
        signal(SIGTERM, SIG_IGN)
        let shutdown = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        shutdown.setEventHandler {
            guard !startup.isCancelled else { return }
            startup.cancel()
            Task { @MainActor in
                await startup.value
                for service in services.reversed() { await service.stop() }
                await server.stop()
                exit(0)
            }
        }
        shutdown.resume()
        withExtendedLifetime(shutdown) { app.run() }
    } else {
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate(hub: hub, server: server, services: services, logger: logger, paths: paths)
        app.delegate = delegate
        signal(SIGTERM, SIG_IGN)
        let shutdown = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        shutdown.setEventHandler { MainActor.assumeIsolated { delegate.terminateForSignal() } }
        shutdown.resume()
        withExtendedLifetime((delegate, shutdown)) { app.run() }
    }
}

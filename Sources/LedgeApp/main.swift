import AppKit
import Foundation
import LedgeCore
import LedgeServer

// Composition root: Hub -> services -> servers -> window. Environment overrides for tests and dev runs:
// LEDGE_HOME (all on-disk state), LEDGE_UI_DIR (built UI), LEDGE_PORT (loopback UI port, default 47821).
let logger = StderrLogger()
let paths = Paths.fromEnvironment()
let bundledUI = Bundle.main.resourceURL?.appendingPathComponent("ui", isDirectory: true)
let serverConfig = ServerConfig.fromEnvironment(bundledUI: bundledUI)
let hub = Hub(paths: paths, logger: logger)

let server: LedgeServer
do {
    server = try LedgeServer(hub: hub, config: serverConfig, ingestHandler: Composition.ingestHandler(), logger: logger)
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
    app.setActivationPolicy(.regular)
    let delegate = AppDelegate(hub: hub, server: server, services: Composition.services(), logger: logger)
    app.delegate = delegate   // NSApplication holds it weakly; `app.run()` below never returns, so `delegate` stays alive
    withExtendedLifetime(delegate) { app.run() }
}

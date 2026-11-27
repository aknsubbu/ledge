import Foundation

/// Every on-disk location Ledge uses. `LEDGE_HOME` (tests, spikes) replaces both roots so nothing
/// outside the given directory is touched. Paths under `dotLedge` contain no spaces on purpose: they
/// are typed into Claude as `@path` and into hook commands.
public struct Paths: Sendable, Equatable {
    public let appSupport: URL
    public let dotLedge: URL

    public init(appSupport: URL, dotLedge: URL) {
        self.appSupport = appSupport
        self.dotLedge = dotLedge
    }

    /// `~/Library/Application Support/Ledge` and `~/.ledge`.
    public static func `default`() -> Paths {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return Paths(
            appSupport: home.appendingPathComponent("Library/Application Support/Ledge", isDirectory: true),
            dotLedge: home.appendingPathComponent(".ledge", isDirectory: true)
        )
    }

    /// `LEDGE_HOME` set: `appSupport = $LEDGE_HOME`, `dotLedge = $LEDGE_HOME/dot`. Unset: `default()`.
    /// Takes the environment as a parameter so tests never have to mutate process state.
    public static func fromEnvironment(_ env: [String: String] = ProcessInfo.processInfo.environment) -> Paths {
        guard let home = env["LEDGE_HOME"], !home.isEmpty else { return .default() }
        let root = URL(fileURLWithPath: home, isDirectory: true)
        return Paths(appSupport: root, dotLedge: root.appendingPathComponent("dot", isDirectory: true))
    }

    public var run: URL { appSupport.appendingPathComponent("run", isDirectory: true) }
    public var ingestSocket: URL { run.appendingPathComponent("ingest.sock") }
    /// Single-instance lock (`flock`), held for the life of the app.
    public var lockFile: URL { run.appendingPathComponent("ledge.lock") }
    public var tokenFile: URL { appSupport.appendingPathComponent("token") }
    public var binDir: URL { dotLedge.appendingPathComponent("bin", isDirectory: true) }
    public var originalStatusline: URL { dotLedge.appendingPathComponent("original-statusline.json") }
    public var captures: URL { dotLedge.appendingPathComponent("captures", isDirectory: true) }
    public var canvas: URL { dotLedge.appendingPathComponent("canvas", isDirectory: true) }
}

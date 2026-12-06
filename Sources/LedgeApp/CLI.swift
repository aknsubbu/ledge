import Foundation
import LedgeCore
import LedgeClaude

enum CLI {
    private struct PathOutput: Encodable {
        var appSupport: String
        var run: String
        var ingestSocket: String
        var tokenFile: String
        var binDir: String
    }

    static func printPaths(_ paths: Paths) throws -> Data {
        try JSONEncoder().encode(PathOutput(
            appSupport: paths.appSupport.path,
            run: paths.run.path,
            ingestSocket: paths.ingestSocket.path,
            tokenFile: paths.tokenFile.path,
            binDir: paths.binDir.path
        ))
    }

    static func run(
        arguments: [String], paths: Paths, env: [String: String] = ProcessInfo.processInfo.environment,
        uninstall: (URL, Paths) throws -> Void = uninstallHooks
    ) -> Int32? {
        guard let command = arguments.first else { return nil }
        if arguments == ["--print-paths"] {
            do {
                FileHandle.standardOutput.write(try printPaths(paths))
                FileHandle.standardOutput.write(Data([0x0a]))
                return 0
            } catch {
                return 1
            }
        }
        guard command == "--uninstall-hooks" else { return usage() }
        var home: URL?
        var config: String?
        var options = arguments.dropFirst().makeIterator()
        while let option = options.next() {
            guard let value = options.next(), !value.isEmpty, !value.hasPrefix("--") else { return usage() }
            switch option {
            case "--home" where home == nil: home = URL(fileURLWithPath: value, isDirectory: true)
            case "--config-dir" where config == nil: config = value
            default: return usage()
            }
        }
        do {
            var settingsEnv = env
            if let config { settingsEnv["CLAUDE_CONFIG_DIR"] = config }
            else if let home { settingsEnv["CLAUDE_CONFIG_DIR"] = home.appendingPathComponent(".claude").path }
            let target = try InstallerService.defaultSettingsPath(env: settingsEnv)
            let targetPaths = home.map {
                Paths(appSupport: $0.appendingPathComponent("Library/Application Support/Ledge"),
                      dotLedge: $0.appendingPathComponent(".ledge"))
            } ?? paths
            try uninstall(target, targetPaths)
            return 0
        } catch {
            StderrLogger().log(.error, "cannot uninstall Claude hooks: \(error)")
            return 1
        }
    }

    private static func usage() -> Int32 {
        StderrLogger().log(.error, "Usage: Ledge [--print-paths | --uninstall-hooks [--config-dir <dir>] [--home <dir>]]")
        return 64
    }

    private static func uninstallHooks(_ target: URL, _ paths: Paths) throws {
        let shim = ShimPaths(hook: paths.binDir.appendingPathComponent("ledge-hook").path,
                             statusline: paths.binDir.appendingPathComponent("ledge-statusline").path)
        try InstallerService(settingsPath: target, savedStatuslinePath: paths.originalStatusline,
                             shim: shim, deployer: nil, logger: StderrLogger()).uninstall()
    }
}

import Foundation
import LedgeCore
import LedgeClaude
import LedgeProto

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
        uninstall: ((URL, Paths) throws -> Void)? = nil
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
            if let uninstall {
                try uninstall(target, targetPaths)
                return 0
            }

            let agentHome = home ?? (config == nil ? FileManager.default.homeDirectoryForCurrentUser : nil)
            let agentEnv = home.map { root in
                env.filter { key, value in
                    (key == "CODEX_HOME" || key == "COPILOT_HOME") && value.hasPrefix("/") &&
                        URL(fileURLWithPath: value).pathComponents.starts(with: root.pathComponents)
                }
            } ?? env
            let shim = ShimPaths(hook: targetPaths.binDir.appendingPathComponent("ledge-hook").path,
                                 statusline: targetPaths.binDir.appendingPathComponent("ledge-statusline").path)
            let service = InstallerService(settingsPath: target, savedStatuslinePath: targetPaths.originalStatusline,
                                          shim: shim, deployer: nil, logger: StderrLogger(), agentHome: agentHome, agentEnv: agentEnv)

            if let config { try requireContained(target, in: URL(fileURLWithPath: config)) }
            else if let home { try requireContained(target, in: home) }
            if let home { try requireContained(targetPaths.originalStatusline, in: home) }

            // A config-only invocation authorizes this Claude file. Avoid the real user's
            // saved status line unless the caller also supplied a home or isolated Ledge state.
            let scopedState = home != nil || targetPaths.dotLedge != Paths.default().dotLedge
            try service.uninstall(useSavedStatusline: config == nil || scopedState)
            if let agentHome {
                for agent in AgentKind.allCases where agent != .claude {
                    let file: URL
                    do { file = try AgentHookPlanner.configPath(agent, home: agentHome, env: agentEnv) }
                    catch let error as LedgeError where error.code == .unavailable {
                        // LEDGE_HOME with no agent config override has no safe target.
                        continue
                    }
                    if let home { try requireContained(file, in: home) }
                    try service.uninstall(agent: agent)
                }
            }
            return 0
        } catch {
            StderrLogger().log(.error, "cannot uninstall Ledge hooks: \(error)")
            return 1
        }
    }

    private static func usage() -> Int32 {
        StderrLogger().log(.error, "Usage: Ledge [--print-paths | --uninstall-hooks [--config-dir <dir>] [--home <dir>]]")
        return 64
    }

    private static func requireContained(_ file: URL, in root: URL) throws {
        let directory = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard file.resolvingSymlinksInPath().standardizedFileURL.pathComponents.starts(with: directory) else {
            throw LedgeError(code: .badRequest, message: "Config path resolves outside the requested directory")
        }
    }
}

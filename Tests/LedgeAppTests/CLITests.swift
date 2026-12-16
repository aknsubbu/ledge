import Foundation
import LedgeCore
import LedgeProto
import LedgeClaude
import Testing
@testable import LedgeApp

@Test func printPathsUsesOverriddenRoot() throws {
    let paths = Paths.fromEnvironment(["LEDGE_HOME": "/tmp/ledge-print-paths-test"])
    let data = try CLI.printPaths(paths)
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
    #expect(json == [
        "appSupport": "/tmp/ledge-print-paths-test",
        "run": "/tmp/ledge-print-paths-test/run",
        "ingestSocket": "/tmp/ledge-print-paths-test/run/ingest.sock",
        "tokenFile": "/tmp/ledge-print-paths-test/token",
        "binDir": "/tmp/ledge-print-paths-test/dot/bin",
    ])
}

@Test func uninstallRestoresFixtureAndIsIdempotent() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = root.appendingPathComponent("config")
    let paths = Paths.fromEnvironment(["LEDGE_HOME": root.appendingPathComponent("state").path])
    try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: paths.dotLedge, withIntermediateDirectories: true)
    let original = "{\"type\":\"command\",\"command\":\"printf original\"}"
    try Data(original.utf8).write(to: paths.originalStatusline)
    let hook = paths.binDir.appendingPathComponent("ledge-hook").path
    let wrapper = paths.binDir.appendingPathComponent("ledge-statusline").path
    let fixture: [String: Any] = [
        "hooks": ["SessionStart": [["hooks": [["type": "command", "command": hook + " SessionStart"]]]]],
        "statusLine": ["type": "command", "command": wrapper],
        "permissions": ["allow": ["Read"]]
    ]
    let file = config.appendingPathComponent("settings.json")
    try JSONSerialization.data(withJSONObject: fixture).write(to: file)
    let args = ["--uninstall-hooks", "--config-dir", config.path]
    #expect(CLI.run(arguments: args, paths: paths, env: ["LEDGE_HOME": paths.appSupport.path]) == 0)
    let restored = try Data(contentsOf: file)
    let settings = try #require(JSONSerialization.jsonObject(with: restored) as? [String: Any])
    #expect(settings["hooks"] == nil)
    #expect((settings["statusLine"] as? [String: String])?["command"] == "printf original")
    #expect((settings["permissions"] as? [String: [String]])?["allow"] == ["Read"])
    #expect(CLI.run(arguments: args, paths: paths, env: ["LEDGE_HOME": paths.appSupport.path]) == 0)
    #expect(try Data(contentsOf: file) == restored)
}

@Test func uninstallCLIReportsUsageAndFailure() {
    let paths = Paths.fromEnvironment(["LEDGE_HOME": "/tmp/ledge-cli-unused"])
    #expect(CLI.run(arguments: ["--unknown"], paths: paths) == 64)
    #expect(CLI.run(arguments: ["--uninstall-hooks", "--config-dir"], paths: paths) == 64)
    #expect(CLI.run(arguments: ["--uninstall-hooks", "--config-dir", "/tmp/fixture"], paths: paths) { _, _ in
        throw POSIXError(.EPERM)
    } == 1)
}

@Test func reviewUninstallRemovesEveryAgentFromExplicitHome() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = Paths(appSupport: home.appendingPathComponent("state"), dotLedge: home.appendingPathComponent(".ledge"))
    let hook = paths.binDir.appendingPathComponent("ledge-hook").path
    let original: JSONValue = .object(["owner": .bool(true)])
    let env = ["CODEX_HOME": home.appendingPathComponent("custom-codex").path]
    var files: [URL] = []
    for agent in AgentKind.allCases where agent != .claude {
        let url = try AgentHookPlanner.configPath(agent, home: home, env: env)
        let plan = try AgentHookPlanner.planned(agent, config: original, hook: hook, holdSec: 50)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Copilot's format version belongs to the config even after removing its only hook.
        try JSONEncoder().encode(plan.newSettings).write(to: url)
        files.append(url)
    }
    #expect(CLI.run(arguments: ["--uninstall-hooks", "--home", home.path], paths: paths, env: env) == 0)
    for url in files {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
        #expect(value["owner"] == .bool(true))
        #expect(value["hooks"] == nil && value["ledge"] == nil)
    }
}

@Test func reviewExplicitConfigDirSkipsOtherAgentsAndHomeRejectsEscapingLink() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let home = root.appendingPathComponent("home")
    let config = home.appendingPathComponent(".claude")
    let outside = root.appendingPathComponent("other-codex")
    let paths = Paths(appSupport: home.appendingPathComponent("state"), dotLedge: home.appendingPathComponent(".ledge"))
    try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    let hook = paths.binDir.appendingPathComponent("ledge-hook").path
    let plan = try AgentHookPlanner.planned(.codex, config: .object([:]), hook: hook, holdSec: 50)
    let bytes = try JSONEncoder().encode(plan.newSettings)
    let file = outside.appendingPathComponent("hooks.json")
    try bytes.write(to: file)
    let env = ["CODEX_HOME": outside.path]
    #expect(CLI.run(arguments: ["--uninstall-hooks", "--config-dir", config.path], paths: paths, env: env) == 0)
    #expect(try Data(contentsOf: file) == bytes)
    try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".codex"), withDestinationURL: outside)
    #expect(CLI.run(arguments: ["--uninstall-hooks", "--home", home.path], paths: paths, env: env) == 1)
    #expect(try Data(contentsOf: file) == bytes)
}

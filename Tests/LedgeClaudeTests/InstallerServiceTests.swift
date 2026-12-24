import Foundation
import Testing
import CryptoKit
import LedgeProto
import LedgeCore
@testable import LedgeClaude

struct InstallRig {
    let root: URL
    let settings: URL
    let saved: URL
    let service: InstallerService

    init(initial: String? = nil, symlink: Bool = false) throws {
        root = try makeTempDir("c4")
        let dir = root.appendingPathComponent("claude", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        settings = dir.appendingPathComponent("settings.json")
        saved = root.appendingPathComponent("dot/original-statusline.json")
        if let initial {
            if symlink {
                let real = root.appendingPathComponent("dotfiles/real-settings.json")
                try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(initial.utf8).write(to: real)
                try FileManager.default.createSymbolicLink(at: settings, withDestinationURL: real)
            } else {
                try Data(initial.utf8).write(to: settings)
            }
        }
        service = InstallerService(settingsPath: settings, savedStatuslinePath: saved, shim: testShim, deployer: nil, clock: SystemClock())
    }

    func call(_ action: String) async throws -> Data {
        try #require(try await service.handle(action: action, params: Data("{}".utf8)))
    }
    func preview() async throws -> InstallPlan { try JSONDecoder().decode(InstallPlan.self, from: await call("claude.install.preview")) }
    func apply() async throws -> String { try JSONDecoder().decode(ClaudeInstallApplyResult.self, from: await call("claude.install.apply")).backupPath }
    func uninstall() async throws { _ = try await call("claude.install.uninstall") }
    func settingsBytes() throws -> Data { try Data(contentsOf: settings) }
    func settingsValue() throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: settingsBytes()) }
    func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: settings.deletingLastPathComponent().path).sorted() }
    func backups() throws -> [String] { try files().filter { $0.contains(".ledge-backup-") } }
}

func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

@Suite struct InstallerServiceTests {
    static let withPlugin = #"{"env":{"A":"1"},"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"/p/pre.sh"}]}],"Stop":[{"hooks":[{"type":"command","command":"/p/stop.sh"}]}]}}"#
    static let withStatus = #"{"model":"opus","statusLine":{"type":"command","command":"~/.claude/sl.sh","padding":2,"refreshInterval":9}}"#
    static let both = #"{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"/p/pre.sh"}]}]},"statusLine":{"type":"command","command":"~/.claude/sl.sh","padding":1}}"#

    @Test func testApplyWritesBackupByteIdentical() async throws {
        let original = Data(" {\n \"model\" : \"opus\" ,\"x\":1.50}\n".utf8)   // deliberately oddly formatted
        let rig = try InstallRig(initial: String(decoding: original, as: UTF8.self))
        let plan = try await rig.preview()
        #expect(plan.settingsPath == rig.settings.path)
        #expect(!plan.diff.isEmpty)
        let backup = try await rig.apply()
        #expect(backup.contains(".ledge-backup-"))
        #expect(sha(try Data(contentsOf: URL(fileURLWithPath: backup))) == sha(original))
        let attrs = try FileManager.default.attributesOfItem(atPath: backup)
        #expect((attrs[.posixPermissions] as? Int) == 0o600)
        let after = try rig.settingsValue()
        #expect(after["model"]?.stringValue == "opus")
        #expect(after["hooks"]?["PermissionRequest"] != nil)
    }

    @Test func testApplyAtomicNoTempLeftover() async throws {
        let rig = try InstallRig(initial: "{}")
        _ = try await rig.preview()
        _ = try await rig.apply()
        let files = try rig.files()
        #expect(files.count == 2)
        #expect(files.contains("settings.json"))
        #expect(files.allSatisfy { !$0.contains("tmp") })
    }

    @Test func testConcurrentModificationAborts() async throws {
        let rig = try InstallRig(initial: "{}")
        _ = try await rig.preview()
        let mutated = Data(#"{"model":"sonnet"}"#.utf8)
        try mutated.write(to: rig.settings)
        await #expect(throws: LedgeError.self) { _ = try await rig.apply() }
        #expect(try rig.settingsBytes() == mutated)
        #expect(try rig.backups().isEmpty)
    }

    @Test func testTouchOnlyModificationAborts() async throws {
        let rig = try InstallRig(initial: "{}")
        _ = try await rig.preview()
        let future = timeval(tv_sec: Int(Date().timeIntervalSince1970) + 5, tv_usec: 0)
        var times = [future, future]
        #expect(utimes(rig.settings.path, &times) == 0)
        do { _ = try await rig.apply(); Issue.record("apply should abort") }
        catch let e as LedgeError { #expect(e.code == .invalidState) }
        #expect(try rig.settingsBytes() == Data("{}".utf8))
        #expect(try rig.backups().isEmpty)
    }

    @Test func testApplyWithoutPreviewInvalidState() async throws {
        let rig = try InstallRig(initial: "{}")
        do { _ = try await rig.apply(); Issue.record("should throw") }
        catch let e as LedgeError { #expect(e.code == .invalidState) }
        #expect(try rig.settingsBytes() == Data("{}".utf8))
        // a preview is single use
        _ = try await rig.preview(); _ = try await rig.apply()
        do { _ = try await rig.apply(); Issue.record("should throw") }
        catch let e as LedgeError { #expect(e.code == .invalidState) }
    }

    @Test(arguments: [
        "\u{FEFF}{}", "// c\n{}", "{ /* c */ }", #"{"a":1,}"#, #"{"a":"#, "[]", "   ",
    ])
    func testRefusesDirtyInputs(_ text: String) async throws {
        let rig = try InstallRig(initial: text)
        do { _ = try await rig.preview(); Issue.record("preview should refuse") }
        catch let e as LedgeError { #expect(e.code == .badRequest) }
        do { _ = try await rig.apply(); Issue.record("apply should refuse") }
        catch let e as LedgeError { #expect(e.code == .invalidState || e.code == .badRequest) }
        #expect(try rig.settingsBytes() == Data(text.utf8))
        #expect(try rig.backups().isEmpty)
    }

    @Test func testMissingFileCreatesIt() async throws {
        let rig = try InstallRig(initial: nil)
        #expect(!FileManager.default.fileExists(atPath: rig.settings.path))
        let plan = try await rig.preview()
        #expect(plan.changes.contains { $0.event == "PermissionRequest" })
        let backup = try await rig.apply()
        #expect(backup == "")
        #expect(try rig.settingsValue()["hooks"]?["Stop"] != nil)
        #expect(try rig.backups().isEmpty)
    }

    @Test func testEmptyFileTreatedAsEmptyObject() async throws {
        let rig = try InstallRig(initial: "")
        _ = try await rig.preview()
        let backup = try await rig.apply()
        #expect(sha(try Data(contentsOf: URL(fileURLWithPath: backup))) == sha(Data()))
        #expect(try rig.settingsValue()["statusLine"] != nil)
    }

    @Test func testAlreadyInstalledWritesNothing() async throws {
        let rig = try InstallRig(initial: "{}")
        _ = try await rig.preview(); _ = try await rig.apply()
        let bytes = try rig.settingsBytes()
        let plan = try await rig.preview()
        #expect(plan.alreadyInstalled && plan.changes.isEmpty && plan.diff.isEmpty)
        #expect(try await rig.apply() == "")
        #expect(try rig.settingsBytes() == bytes)
        #expect(try rig.backups().count == 1)
    }

    @Test func testSymlinkedSettingsKeepsLink() async throws {
        let rig = try InstallRig(initial: "{}", symlink: true)
        _ = try await rig.preview(); _ = try await rig.apply()
        let dest = try FileManager.default.destinationOfSymbolicLink(atPath: rig.settings.path)
        #expect(dest.hasSuffix("dotfiles/real-settings.json"))
        #expect(try rig.settingsValue()["hooks"]?["PermissionRequest"] != nil)
        let real = URL(fileURLWithPath: dest)
        let v = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: real))
        #expect(v["statusLine"] != nil)
    }

    @Test(arguments: [#"{}"#, InstallerServiceTests.withPlugin, InstallerServiceTests.withStatus, InstallerServiceTests.both])
    func testUninstallRoundTripEqualsOriginal(_ original: String) async throws {
        let rig = try InstallRig(initial: original)
        let before = try rig.settingsValue()
        _ = try await rig.preview(); _ = try await rig.apply()
        #expect(try rig.settingsValue() != before)
        try await rig.uninstall()
        #expect(try rig.settingsValue() == before)
        #expect(!FileManager.default.fileExists(atPath: rig.saved.path))
    }

    @Test func testApplySavesOriginalStatusLineObject() async throws {
        let rig = try InstallRig(initial: Self.withStatus)
        _ = try await rig.preview(); _ = try await rig.apply()
        let savedValue = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: rig.saved))
        #expect(savedValue == (try parseJSON(#"{"type":"command","command":"~/.claude/sl.sh","padding":2,"refreshInterval":9}"#)))
    }

    @Test func testUninstallLeavesForeignEditsAlone() async throws {
        let rig = try InstallRig(initial: "{}")
        _ = try await rig.preview(); _ = try await rig.apply()
        var v = try rig.settingsValue().objectValue!
        var hooks = v["hooks"]!.objectValue!
        var stop = hooks["Stop"]!.arrayValue!
        stop.append(try parseJSON(#"{"hooks":[{"type":"command","command":"/user/added.sh"}]}"#))
        hooks["Stop"] = .array(stop)
        v["hooks"] = .object(hooks)
        v["model"] = .string("haiku")
        try JSONEncoder().encode(JSONValue.object(v)).write(to: rig.settings)
        try await rig.uninstall()
        let after = try rig.settingsValue()
        #expect(after["model"]?.stringValue == "haiku")
        #expect(groups(after, "Stop") == [try parseJSON(#"{"hooks":[{"type":"command","command":"/user/added.sh"}]}"#)])
        #expect(after["hooks"]?["PermissionRequest"] == nil)
        #expect(after["statusLine"] == nil)
    }

    @Test func testUninstallWhenStatusLineChangedByUserLeavesIt() async throws {
        let rig = try InstallRig(initial: Self.withStatus)
        _ = try await rig.preview(); _ = try await rig.apply()
        var v = try rig.settingsValue().objectValue!
        let mine = try parseJSON(#"{"type":"command","command":"/user/own-statusline.sh"}"#)
        v["statusLine"] = mine
        try JSONEncoder().encode(JSONValue.object(v)).write(to: rig.settings)
        try await rig.uninstall()
        #expect(try rig.settingsValue()["statusLine"] == mine)
        #expect(try rig.settingsValue()["hooks"] == nil)
    }

    @Test func testUninstallMakesBackupFirst() async throws {
        let rig = try InstallRig(initial: "{}")
        _ = try await rig.preview(); _ = try await rig.apply()
        let installed = try rig.settingsBytes()
        try await rig.uninstall()
        let backups = try rig.backups()
        #expect(backups.count == 2)   // one from apply, one from uninstall (distinct names even within the same millisecond)
        let datas = try backups.map { try Data(contentsOf: rig.settings.deletingLastPathComponent().appendingPathComponent($0)) }
        #expect(datas.contains { sha($0) == sha(installed) })
    }

    @Test func testDefaultSettingsPathResolver() throws {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        #expect(try InstallerService.defaultSettingsPath(env: ["CLAUDE_CONFIG_DIR": "/x"], home: home).path == "/x/settings.json")
        #expect(try InstallerService.defaultSettingsPath(env: [:], home: home).path == "/Users/someone/.claude/settings.json")
        #expect(try InstallerService.defaultSettingsPath(env: ["CLAUDE_CONFIG_DIR": ""], home: home).path == "/Users/someone/.claude/settings.json")
        #expect(try InstallerService.defaultSettingsPath(env: ["LEDGE_HOME": "/t", "CLAUDE_CONFIG_DIR": "/x"], home: home).path == "/x/settings.json")
        do {
            _ = try InstallerService.defaultSettingsPath(env: ["LEDGE_HOME": "/t"], home: home)
            Issue.record("should refuse")
        } catch let e as LedgeError {
            #expect(e.code == .unavailable)
            #expect(e.message == "Refusing to touch ~/.claude while LEDGE_HOME is set")
        }
    }

    @Test func testNoRealHomeAccess() async throws {
        let rig = try InstallRig(initial: Self.both)
        let plan = try await rig.preview()
        _ = try await rig.apply(); try await rig.uninstall()
        let tempRoot = rig.root.path
        #expect(plan.settingsPath.hasPrefix(tempRoot))
        #expect(!plan.settingsPath.contains("/.claude/settings.json"))
        #expect(try rig.files().allSatisfy { $0 == "settings.json" || $0.hasPrefix("settings.json.ledge-backup-") })
    }

    @Test func testUnknownActionIsNotMine() async throws {
        let rig = try InstallRig(initial: "{}")
        #expect(try await rig.service.handle(action: "proc.terminate", params: Data("{}".utf8)) == nil)
    }

    @Test func testApprovalTimeoutFeedsHookTimeout() async throws {
        let root = try makeTempDir("c4t")
        let settings = root.appendingPathComponent("settings.json")
        let svc = InstallerService(settingsPath: settings, savedStatuslinePath: root.appendingPathComponent("o.json"),
                                   shim: testShim, deployer: nil, clock: SystemClock(), approvalTimeoutSec: 90)
        _ = try await svc.handle(action: "claude.install.preview", params: Data("{}".utf8))
        _ = try await svc.handle(action: "claude.install.apply", params: Data("{}".utf8))
        let v = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: settings))
        #expect(groups(v, "PermissionRequest")[0]["hooks"]?[0]?["timeout"]?.intValue == 110)
    }

    @Test func connectionChecksNeverPrepareAnApplyOrLeakConfigAndTrackEachAgent() async throws {
        let home = try makeTempDir("connections")
        let settings = home.appendingPathComponent("claude.json")
        try Data("invalid".utf8).write(to: settings)
        let service = InstallerService(settingsPath: settings, savedStatuslinePath: home.appendingPathComponent("saved.json"),
                                       shim: testShim, deployer: nil, agentHome: home)
        let initial = await service.agentConnections()
        #expect(initial == ["codex": false, "copilot": false, "antigravity": false, "grok": false])
        await #expect(throws: LedgeError.self) { try await service.apply(agent: .codex) }
        try Data(#"{"env":{"SECRET":"private"}}"#.utf8).write(to: settings)
        for agent in AgentKind.allCases {
            let preview = try await service.preview(agent: agent)
            #expect(await service.agentConnections()[agent.rawValue] == false)
            _ = try await service.apply(agent: agent, previewId: preview.previewId)
            #expect(await service.agentConnections()[agent.rawValue] == true)
        }
        let all = await service.agentConnections()
        #expect(all.count == AgentKind.allCases.count)
        #expect(all.values.allSatisfy { $0 })
        try service.uninstall(agent: .codex)
        #expect(await service.agentConnections()["codex"] == false)
        #expect(await service.agentConnections()["claude"] == true)
        try Data("{}".utf8).write(to: settings, options: .atomic)
        #expect(await service.agentConnections()["claude"] == false)
    }

    @Test func perAgentPendingPreviewIsIsolated() async throws {
        let home = try makeTempDir("c4p")
        let claudeSettings = home.appendingPathComponent(".claude/settings.json")
        let svc = InstallerService(
            settingsPath: claudeSettings,
            savedStatuslinePath: home.appendingPathComponent(".ledge/original-statusline.json"),
            shim: ShimPaths(hook: home.appendingPathComponent(".ledge/bin/ledge-hook").path,
                            statusline: home.appendingPathComponent(".ledge/bin/ledge-statusline").path),
            deployer: nil,
            clock: SystemClock(),
            agentHome: home
        )
        let claudeParams = try JSONEncoder().encode(ClaudeInstallParams(agent: .claude))
        let codexParams = try JSONEncoder().encode(ClaudeInstallParams(agent: .codex))
        let grokParams = try JSONEncoder().encode(ClaudeInstallParams(agent: .grok))

        // Previewing Claude does not allow applying Codex.
        _ = try await svc.handle(action: "claude.install.preview", params: claudeParams)
        do {
            _ = try await svc.handle(action: "claude.install.apply", params: codexParams)
            Issue.record("apply for codex should require codex preview")
        } catch let e as LedgeError {
            #expect(e.code == .invalidState)
        }

        // Previewing and uninstalling Grok does not clear Claude's pending preview.
        _ = try await svc.handle(action: "claude.install.preview", params: grokParams)
        _ = try await svc.handle(action: "claude.install.uninstall", params: grokParams)

        // Previewing Codex alongside Claude keeps both independent.
        _ = try await svc.handle(action: "claude.install.preview", params: codexParams)
        _ = try await svc.handle(action: "claude.install.apply", params: codexParams)
        #expect(!FileManager.default.fileExists(atPath: claudeSettings.path))
        let codexPath = try AgentHookPlanner.configPath(.codex, home: home, env: [:])
        #expect(FileManager.default.fileExists(atPath: codexPath.path))

        // Claude's earlier preview is still intact and applies to Claude only.
        _ = try await svc.handle(action: "claude.install.apply", params: claudeParams)
        #expect(FileManager.default.fileExists(atPath: claudeSettings.path))
        let grokPath = try AgentHookPlanner.configPath(.grok, home: home, env: [:])
        #expect(!FileManager.default.fileExists(atPath: grokPath.path))
    }

    @Test(arguments: AgentKind.allCases)
    func applyDeploysShimForEveryAgent(_ agent: AgentKind) async throws {
        let root = try makeTempDir("c4s")
        let home = root.appendingPathComponent("home", isDirectory: true)
        let helpersDir = root.appendingPathComponent("Ledge.app/Contents/Helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: helpersDir, withIntermediateDirectories: true)
        try Data("HOOK-BIN".utf8).write(to: helpersDir.appendingPathComponent("ledge-hook"))
        try Data("SL-BIN".utf8).write(to: helpersDir.appendingPathComponent("ledge-statusline"))

        let binDir = root.appendingPathComponent("dot/bin", isDirectory: true)
        let runner = FakeCommandRunner()
        let deployer = ShimDeployer(binDir: binDir, helpersDir: helpersDir, runner: runner)
        let hookPath = binDir.appendingPathComponent("ledge-hook").path
        let statuslinePath = binDir.appendingPathComponent("ledge-statusline").path
        let svc = InstallerService(
            settingsPath: home.appendingPathComponent(".claude/settings.json"),
            savedStatuslinePath: root.appendingPathComponent("dot/original-statusline.json"),
            shim: ShimPaths(hook: hookPath, statusline: statuslinePath),
            deployer: deployer,
            clock: SystemClock(),
            agentHome: home
        )

        let params = try JSONEncoder().encode(ClaudeInstallParams(agent: agent))
        let previewData = try #require(try await svc.handle(action: "claude.install.preview", params: params))
        let plan = try JSONDecoder().decode(InstallPlan.self, from: previewData)
        #expect(!FileManager.default.fileExists(atPath: hookPath))

        _ = try await svc.handle(action: "claude.install.apply", params: params)

        #expect(FileManager.default.fileExists(atPath: hookPath))
        #expect(try Data(contentsOf: URL(fileURLWithPath: hookPath)) == Data("HOOK-BIN".utf8))
        #expect(runner.calls.contains { $0.args.contains(hookPath) && $0.args.last == "--selftest" })
        let configText = try String(contentsOfFile: plan.settingsPath, encoding: .utf8)
        #expect(configText.contains(hookPath))
    }

    @Test(arguments: [AgentKind.codex, .copilot, .antigravity, .grok])
    func nonClaudeRoundTripWithBackup(_ agent: AgentKind) async throws {
        let home = try makeTempDir("c4rt")
        let hookPath = home.appendingPathComponent(".ledge/bin/ledge-hook").path
        let svc = InstallerService(
            settingsPath: home.appendingPathComponent(".claude/settings.json"),
            savedStatuslinePath: home.appendingPathComponent(".ledge/original-statusline.json"),
            shim: ShimPaths(hook: hookPath, statusline: home.appendingPathComponent(".ledge/bin/ledge-statusline").path),
            deployer: nil,
            clock: SystemClock(),
            agentHome: home
        )
        let configURL = try AgentHookPlanner.configPath(agent, home: home, env: [:])
        try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = try AgentHookPlannerTests.foreignConfig(agent)
        try Data((InstallPlanner.canonicalText(original) + "\n").utf8).write(to: configURL)

        let params = try JSONEncoder().encode(ClaudeInstallParams(agent: agent))
        _ = try await svc.handle(action: "claude.install.preview", params: params)
        let applyData = try #require(try await svc.handle(action: "claude.install.apply", params: params))
        let applyRes = try JSONDecoder().decode(ClaudeInstallApplyResult.self, from: applyData)
        #expect(applyRes.backupPath.contains(".ledge-backup-"))
        #expect(try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: configURL)) != original)

        _ = try await svc.handle(action: "claude.install.uninstall", params: params)
        #expect(try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: configURL)) == original)
    }

    @Test func reviewApplyRequiresTheReturnedPreviewId() async throws {
        let rig = try InstallRig(initial: "{}")
        func previewID() async throws -> String {
            let data = try await rig.call("claude.install.preview")
            return try #require(JSONDecoder().decode(JSONValue.self, from: data)["previewId"]?.stringValue)
        }
        func apply(_ id: String) async throws {
            let params = try JSONEncoder().encode(["previewId": id])
            _ = try await rig.service.handle(action: "claude.install.apply", params: params)
        }
        let stale = try await previewID()
        // A second window opening Settings sees the same change, so what the first one reviewed stays valid.
        #expect(try await previewID() == stale)
        try Data("{ }".utf8).write(to: rig.settings)
        let current = try await previewID()
        #expect(current != stale)
        do { try await apply(stale); Issue.record("stale preview applied") }
        catch let e as LedgeError { #expect(e.code == .invalidState && e.message == "preview again") }
        #expect(try rig.settingsBytes() == Data("{ }".utf8))
        let again = try await previewID()
        try await apply(again)
        #expect(try !rig.backups().isEmpty)
    }

    @Test func reviewDuplicateKeysInUTF16Config() async throws {
        let rig = try InstallRig()
        let clean = try #require(#"{"set":[{"key":1},{"key":2}]}"#.data(using: .utf16LittleEndian))
        try clean.write(to: rig.settings)
        _ = try await rig.preview()
        let repeated = try #require(#"{"set":[{"key":1,"key":2}]}"#.data(using: .utf16LittleEndian))
        try repeated.write(to: rig.settings)
        await #expect(throws: LedgeError.self) { _ = try await rig.preview() }
        #expect(try rig.settingsBytes() == repeated)
    }

    @Test(arguments: [#"{"same":1,"same":2}"#, #"{"objects":[{"key":true,"\u006bey":false}]}"#])
    func reviewDuplicateConfigRefused(_ input: String) async throws {
        let rig = try InstallRig(initial: input)
        await #expect(throws: LedgeError.self) { _ = try await rig.preview() }
        #expect(try rig.settingsBytes() == Data(input.utf8))
        #expect(try rig.backups().isEmpty)
    }

}

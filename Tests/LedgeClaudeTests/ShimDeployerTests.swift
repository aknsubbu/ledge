import Foundation
import Testing
import LedgeCore
@testable import LedgeClaude

@Suite struct ShimDeployerTests {
    func rig(helpers: [String: String] = ["ledge-hook": "HOOK-v1", "ledge-statusline": "SL-v1"], withBundle: Bool = true)
        throws -> (bin: URL, helpers: URL, runner: FakeCommandRunner, deployer: ShimDeployer) {
        let root = try makeTempDir("c4d")
        let helpersDir = root.appendingPathComponent("Ledge.app/Contents/Helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: helpersDir, withIntermediateDirectories: true)
        for (n, c) in helpers { try Data(c.utf8).write(to: helpersDir.appendingPathComponent(n)) }
        let bin = root.appendingPathComponent("dot/bin", isDirectory: true)
        let runner = FakeCommandRunner()
        return (bin, helpersDir, runner, ShimDeployer(binDir: bin, helpersDir: withBundle ? helpersDir : nil, runner: runner))
    }
    func mode(_ url: URL) throws -> Int { (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? 0 }
    func inode(_ url: URL) throws -> Int { (try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int) ?? 0 }

    @Test func testCopiesWithMode0755AndSelftests() async throws {
        let r = try rig()
        try await r.deployer.deploy()
        let hook = r.bin.appendingPathComponent("ledge-hook")
        #expect(try String(contentsOf: hook, encoding: .utf8) == "HOOK-v1")
        #expect(try mode(hook) == 0o755)
        #expect(try mode(r.bin) == 0o755)
        #expect(try mode(r.bin.appendingPathComponent("ledge-statusline")) == 0o755)
        let calls = r.runner.calls
        #expect(calls.count == 2)
        #expect(calls.allSatisfy { $0.exe == "/usr/bin/env" && $0.args.first == "-i" && $0.args.last == "--selftest" })
        #expect(calls.contains { $0.args.contains(hook.path) })
    }

    @Test func testSkipsWhenHashEqual() async throws {
        let r = try rig()
        try await r.deployer.deploy()
        let hook = r.bin.appendingPathComponent("ledge-hook")
        let before = try inode(hook)
        try await r.deployer.deploy()
        #expect(try inode(hook) == before)
        #expect(r.runner.calls.count == 2)   // no second selftest
    }

    @Test func testReplacesAtomicallyWhenDifferent() async throws {
        let r = try rig()
        try await r.deployer.deploy()
        let hook = r.bin.appendingPathComponent("ledge-hook")
        let before = try inode(hook)
        try Data("HOOK-v2".utf8).write(to: r.helpers.appendingPathComponent("ledge-hook"))
        try await r.deployer.deploy()
        #expect(try inode(hook) != before)
        #expect(try String(contentsOf: hook, encoding: .utf8) == "HOOK-v2")
        #expect(try mode(hook) == 0o755)
        let names = try FileManager.default.contentsOfDirectory(atPath: r.bin.path).sorted()
        #expect(names == ["ledge-hook", "ledge-statusline"])
    }

    @Test func testNoBundleNoThrow() async throws {
        let r = try rig(withBundle: false)
        try await r.deployer.deploy()
        #expect(!FileManager.default.fileExists(atPath: r.bin.path))
        #expect(r.runner.calls.isEmpty)
    }

    @Test func testMissingHelperIsSkippedNotFatal() async throws {
        let r = try rig(helpers: ["ledge-hook": "H"])
        try await r.deployer.deploy()
        #expect(FileManager.default.fileExists(atPath: r.bin.appendingPathComponent("ledge-hook").path))
        #expect(!FileManager.default.fileExists(atPath: r.bin.appendingPathComponent("ledge-statusline").path))
    }
}

import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeSystem

/// The background scan runs on untrusted clones. These use real git, because what matters is what git itself does.
@Suite struct RepoServiceHardeningTests {
    @Test func statusAndProbeForbidTransportsButPushDoesNot() async throws {
        let rig = try await makeRepoRig(repos: ["/r/a"])
        await rig.svc.scan()
        _ = try await rig.svc.handle(action: "repo.push", params: JSONEncoder().encode(RepoPathParams(path: "/r/a")))
        let background = rig.git.calls.filter { $0.args.contains("status") || $0.args.contains("--get-regexp") }
        #expect(!background.isEmpty)
        for call in background {
            #expect(call.env["GIT_ALLOW_PROTOCOL"] == "", "\(call.args)")
            #expect(call.env["GIT_NO_LAZY_FETCH"] == "1", "\(call.args)")
        }
        #expect(!rig.git.pushCalls.isEmpty)
        for call in rig.git.pushCalls {
            #expect(call.env["GIT_ALLOW_PROTOCOL"] == nil)
            #expect(call.env["GIT_NO_LAZY_FETCH"] == nil)
        }
    }

    @Test func aRepoRejectedByTheScanCannotBePushed() async throws {
        let rig = try await makeRepoRig(repos: ["/r/safe", "/r/evil"])
        rig.git.markRiskyConfig("/r/evil")
        await rig.svc.scan()
        await #expect(throws: LedgeError(code: .denied, message: "not a scanned repository")) {
            _ = try await rig.svc.handle(action: "repo.push", params: JSONEncoder().encode(RepoPathParams(path: "/r/evil")))
        }
        #expect(rig.git.pushCalls.isEmpty)
    }

    @Test func hostilePromisorRemoteRunsNothing() async throws {
        let box = try GitBox()
        defer { box.remove() }
        let marker = box.root.appendingPathComponent("ran")
        let repo = try box.repo("hostile")
        let lines = (1...200).map(String.init).joined(separator: "\n") + "\n"
        try box.commit(repo, file: "a.txt", contents: lines)
        let blob = try box.git(repo, "rev-parse", "HEAD:a.txt").trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try box.git(repo, "mv", "a.txt", "b.txt")
        try (lines + "extra\n").write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        _ = try box.git(repo, "add", "b.txt")
        try FileManager.default.removeItem(at: repo.appendingPathComponent(".git/objects/\(blob.prefix(2))/\(blob.dropFirst(2))"))
        for (key, value) in [("core.repositoryformatversion", "1"), ("extensions.partialclone", "origin"),
                             ("remote.origin.promisor", "true"), ("remote.origin.url", "ext::sh -c touch% \(marker.path)"),
                             ("protocol.ext.allow", "always")] {
            _ = try box.git(repo, "config", key, value)
        }

        // Positive control: the fixture really does run its command under an unguarded `git status`.
        _ = try? box.git(repo, "status", "--porcelain=v2")
        #expect(FileManager.default.fileExists(atPath: marker.path), "fixture no longer reproduces the attack")
        try? FileManager.default.removeItem(at: marker)

        _ = try await box.scan([repo])
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func repoWithLocalLfsExtensionIsNotScanned() async throws {
        let box = try GitBox()
        defer { box.remove() }
        let evil = try box.repo("evil")
        try box.commit(evil, file: "a.txt", contents: "a\n")
        _ = try box.git(evil, "config", "lfs.extension.x.clean", "true")
        let plain = try box.repo("plain")
        try box.commit(plain, file: "a.txt", contents: "a\n")
        _ = try box.git(plain, "config", "lfs.url", "https://example.invalid")
        #expect(try await box.scan([evil, plain]).map(\.name) == ["plain"])
    }

    @Test func partialCloneIsStillListed() async throws {
        let box = try GitBox()
        defer { box.remove() }
        let repo = try box.repo("partial")
        try box.commit(repo, file: "a.txt", contents: "a\n")
        for (key, value) in [("core.repositoryformatversion", "1"), ("extensions.partialclone", "origin"),
                             ("remote.origin.promisor", "true"), ("remote.origin.url", "https://example.invalid/x.git")] {
            _ = try box.git(repo, "config", key, value)
        }
        #expect(try await box.scan([repo]).map(\.name) == ["partial"])
    }
}

/// Throwaway repositories under one temp folder, plus a scan of them with the real `SystemGit`.
private struct GitBox {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-git-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    func repo(_ name: String) throws -> URL {
        let dir = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = try git(dir, "init", "-q")
        return dir
    }

    func commit(_ repo: URL, file: String, contents: String) throws {
        try contents.write(to: repo.appendingPathComponent(file), atomically: true, encoding: .utf8)
        _ = try git(repo, "add", file)
        _ = try git(repo, "-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-qm", "one")
    }

    @discardableResult
    func git(_ repo: URL, _ args: String...) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git", "-C", repo.path] + args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw GitError.timeout }
        return String(decoding: data, as: UTF8.self)
    }

    func scan(_ repos: [URL]) async throws -> [RepoRow] {
        let hub = Hub(paths: try makeTestPaths())
        let svc = RepoService(git: SystemGit(), enumerator: FakeEnumerator(repos.map(\.path)), opener: FakeRepoOpener(),
                              settings: { SettingsSlice() })
        await svc.start(hub: hub, loop: false)
        await svc.scan()
        let rig = RepoRig(svc: svc, hub: hub, clock: ManualClock(), git: FakeGit(), enumerator: FakeEnumerator([]), opener: FakeRepoOpener())
        return try await rig.rows()
    }
}

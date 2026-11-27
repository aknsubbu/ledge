import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeSystem

private let live = ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"

private func expectRepoFailure(_ code: ErrorCode, _ body: () async throws -> Void) async -> LedgeError? {
    do {
        try await body()
        Issue.record("expected \(code)")
    } catch let e as LedgeError {
        #expect(e.code == code)
        return e
    } catch {
        Issue.record("unexpected error \(error)")
    }
    return nil
}

private func pathParams(_ p: String) -> Data { try! JSONEncoder().encode(RepoPathParams(path: p)) }

private func tempDir() throws -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-repo-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

@Suite struct RepoServiceTests {
    // MARK: parsing

    @Test func testParsePorcelainV2Fixtures() {
        let table: [(name: String, input: String, want: RepoStatus, atRisk: Bool)] = [
            ("clean", RepoFixtures.clean, RepoStatus(branch: "main", uncommitted: 0, ahead: 0, behind: 0, hasUpstream: true, hasCommits: true), false),
            ("mixed", RepoFixtures.mixed, RepoStatus(branch: "feature/x", uncommitted: 4, ahead: 0, behind: 0, hasUpstream: true, hasCommits: true), true),
            ("aheadBehind", RepoFixtures.aheadBehind, RepoStatus(branch: "main", uncommitted: 0, ahead: 3, behind: 1, hasUpstream: true, hasCommits: true), true),
            ("detached", RepoFixtures.detached, RepoStatus(branch: nil, uncommitted: 0, ahead: 0, behind: 0, hasUpstream: false, hasCommits: true), true),
            ("noUpstream", RepoFixtures.noUpstream, RepoStatus(branch: "topic", uncommitted: 0, ahead: 0, behind: 0, hasUpstream: false, hasCommits: true), true),
            ("initial", RepoFixtures.initial, RepoStatus(branch: "main", uncommitted: 0, ahead: 0, behind: 0, hasUpstream: false, hasCommits: false), false),
            ("goneUpstream", RepoFixtures.goneUpstream, RepoStatus(branch: "main", uncommitted: 0, ahead: 0, behind: 0, hasUpstream: true, hasCommits: true), false),
        ]
        for row in table {
            let got = PorcelainV2.parse(row.input)
            #expect(got == row.want, "\(row.name)")
            #expect(got.atRisk == row.atRisk, "\(row.name) atRisk")
        }
    }

    @Test func testAtRiskFormula() {
        for uncommitted in [0, 2] { for ahead in [0, 1] { for upstream in [false, true] { for commits in [false, true] {
            let s = RepoStatus(branch: "x", uncommitted: uncommitted, ahead: ahead, behind: 5, hasUpstream: upstream, hasCommits: commits)
            #expect(s.atRisk == (uncommitted > 0 || ahead > 0 || (!upstream && commits)))
        } } } }
    }

    @Test func testTruncateTail() {
        #expect(RepoOutput.truncateTail("short", maxBytes: 4096) == "short")
        let big = String(repeating: "€", count: 3400) // 10200 bytes; 4096 cuts mid-character
        let cut = RepoOutput.truncateTail(big, maxBytes: 4096)
        #expect(cut.utf8.count <= 4096)
        #expect(cut.utf8.count >= 4093)
        #expect(cut.allSatisfy { $0 == "€" })
    }

    // MARK: enumeration

    @Test func testEnumerationSkipsAndDepth() throws {
        let root = try tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        func mk(_ rel: String) { try! fm.createDirectory(at: root.appendingPathComponent(rel), withIntermediateDirectories: true) }
        mk("a/.git"); mk("a/inner/.git")            // repo; nested repo inside a repo is not reported
        mk("b/c/.git")                              // depth 2: included
        mk("d/e/f/.git")                            // depth 3: excluded
        mk("node_modules/x/.git"); mk(".build/y/.git"); mk("Pods/z/.git")
        mk("g")
        try Data("gitdir: /elsewhere".utf8).write(to: root.appendingPathComponent("g/.git")) // worktree: .git is a file
        mk("real/.git")
        try fm.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: root.appendingPathComponent("real"))

        let found = FileRepoEnumerator().findRepos(roots: [root.path], maxDepth: 2)
        let rel = found.map { String($0.dropFirst(root.path.count + 1)) }.sorted()
        #expect(rel == ["a", "b/c", "g", "real"])
        #expect(FileRepoEnumerator().findRepos(roots: [root.appendingPathComponent("missing").path], maxDepth: 2) == [])
    }

    // MARK: scanning

    @Test func testReposWithFilterOrIncludeConfigAreSkippedAndNeverStatused() async throws {
        let rig = try await makeRepoRig(repos: ["/r/safe", "/r/evil"])
        rig.git.markRiskyConfig("/r/evil")
        await rig.svc.scan()
        #expect(rig.git.statusCalls(for: "/r/evil").isEmpty)
        #expect(rig.git.statusCalls(for: "/r/safe").count == 1)
        #expect(try await rig.rows().map(\.name) == ["safe"])
    }

    @Test func testArgvIsExactAndSafeForSpaces() async throws {
        let rig = try await makeRepoRig(repos: ["/Users/me/Dev/My Repo"])
        await rig.svc.scan()
        let call = try #require(rig.git.statusCalls().first)
        #expect(call.args == ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
                              "-c", "core.untrackedCache=false", "-c", "protocol.allow=never",
                              "-c", "core.attributesFile=/dev/null",
                              "--no-optional-locks", "-C", "/Users/me/Dev/My Repo",
                              "status", "--porcelain=v2", "--branch", "--untracked-files=normal", "--ignore-submodules=all"])
        #expect(call.env["GIT_OPTIONAL_LOCKS"] == "0")
        #expect(call.env["GIT_TERMINAL_PROMPT"] == "0")
        #expect(rig.enumerator.roots == [expandTilde("~/Dev")])
        #expect(rig.enumerator.depth == 2)
        let slice = try #require(try await rig.slice().slice)
        #expect(slice.scannedAt == repoBaseEpoch)
        #expect(slice.rows.map(\.name) == ["My Repo"])
    }

    @Test func testSortAtRiskThenNameCaseInsensitive() async throws {
        let git = FakeGit()
        for p in ["/r/zed", "/r/Yak"] { git.setStatus(p, RepoFixtures.dirty) }
        let rig = try await makeRepoRig(repos: ["/r/beta", "/r/Alpha", "/r/zed", "/r/Yak", "/r/alpine"], git: git)
        await rig.svc.scan()
        let rows = try await rig.rows()
        #expect(rows.map(\.name) == ["Yak", "zed", "Alpha", "alpine", "beta"])
        #expect(rows.map(\.atRisk) == [true, true, false, false, false])
        let first = rows[0]
        #expect(first.branch == "main" && first.uncommitted == 1 && first.hasUpstream)
    }

    @Test func testConcurrencyCappedAtFour() async throws {
        let git = FakeGit()
        git.hold()
        let rig = try await makeRepoRig(repos: (0..<10).map { "/r/repo\($0)" }, git: git)
        let scan = Task { await rig.svc.scan() }
        #expect(await repoWait("4 in flight") { git.inFlight == 4 })
        for _ in 0..<200 { await Task.yield() }
        #expect(git.inFlight == 4)
        git.release()
        await scan.value
        #expect(git.maxInFlight == 4)
        #expect(try await rig.rows().count == 10)
    }

    @Test func testPerRepoTimeoutOmitsRowAndNotesInMessage() async throws {
        let git = FakeGit()
        git.hang("/r/slow")
        let rig = try await makeRepoRig(repos: ["/r/slow", "/r/fine"], git: git)
        let scan = Task { await rig.svc.scan() }
        #expect(await repoWait("slow entered, fine done, one timer left") {
            git.hangEntered == 1 && git.finished == 2 && rig.clock.sleeperCount == 1
        })
        rig.clock.advance(by: .seconds(5))
        await scan.value
        let s = try await rig.slice()
        #expect(s.status == .ok)
        #expect(s.message == "1 repo timed out")
        #expect(s.slice?.rows.map(\.name) == ["fine"])
    }

    @Test func testGitMissingSlicesUnavailable() async throws {
        let git = FakeGit()
        git.setNotInstalled()
        let rig = try await makeRepoRig(repos: ["/r/a", "/r/b"], git: git)
        await rig.svc.scan()
        let s = try await rig.slice()
        #expect(s.status == .unavailable)
        #expect(s.message == "Git not found")
        #expect(s.slice == nil)
    }

    @Test func testScanEvery30s() async throws {
        let rig = try await makeRepoRig(repos: ["/r/a"], loop: true)
        #expect(await repoWait("first scan") { rig.git.statusCalls().count == 1 })
        #expect(await repoWait("loop sleeping") { rig.clock.sleeperCount == 1 })
        rig.clock.advance(by: .seconds(29))
        for _ in 0..<50 { await Task.yield() }
        #expect(rig.git.statusCalls().count == 1)
        rig.clock.advance(by: .seconds(1))
        #expect(await repoWait("second scan") { rig.git.statusCalls().count == 2 })
        await rig.svc.stop()
    }

    @Test func testOnDemandScanCoalesces() async throws {
        let git = FakeGit()
        git.hold()
        let rig = try await makeRepoRig(repos: ["/r/a"], git: git)
        let first = Task { await rig.svc.scan() }
        #expect(await repoWait("scan running") { git.inFlight == 1 })
        await rig.svc.scan() // requested during a running scan: returns at once, queues one rerun
        await rig.svc.scan()
        git.release()
        await first.value
        #expect(git.statusCalls().count == 2)
        #expect(try await rig.rows().count == 1)
    }

    // MARK: push / open validation

    @Test func testPushValidatesPathInScannedRepos() async throws {
        let real = try tempDir()
        defer { try? FileManager.default.removeItem(at: real) }
        let repo = real.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        let link = real.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repo)
        let scanned = RepoPath.canonical(repo.path)

        let rig = try await makeRepoRig(repos: ["/Users/me/Dev/a", scanned])
        await rig.svc.scan()
        let table: [(path: String, expect: ErrorCode?, git: String?)] = [
            ("/Users/me/Dev/a", nil, "/Users/me/Dev/a"),
            ("/Users/me/Dev/a/", nil, "/Users/me/Dev/a"),
            ("/Users/me/Dev/a/../../../etc", .badRequest, nil),
            ("/Users/me/Dev/a/..", .badRequest, nil),
            ("relative/a", .badRequest, nil),
            ("", .badRequest, nil),
            ("/etc", .denied, nil),
            ("/Users/me/Dev/a/sub", .denied, nil),
            ("/Users/me/Dev", .denied, nil),
            (link.path, nil, scanned),
        ]
        for row in table {
            let before = rig.git.pushCalls.count
            if let code = row.expect {
                _ = await expectRepoFailure(code) { _ = try await rig.svc.handle(action: "repo.push", params: pathParams(row.path)) }
                #expect(rig.git.pushCalls.count == before, "\(row.path) must not reach git")
            } else {
                _ = try await rig.svc.handle(action: "repo.push", params: pathParams(row.path))
                #expect(rig.git.pushCalls.count == before + 1)
                #expect(rig.git.pushCalls.last?.args == ["-C", row.git!, "push"], "\(row.path)")
            }
        }
        #expect(try await rig.svc.handle(action: "repo.nope", params: Data("{}".utf8)) == nil)
        _ = await expectRepoFailure(.badRequest) { _ = try await rig.svc.handle(action: "repo.push", params: Data("{}".utf8)) }
    }

    @Test func testPushArgvNeverForces() async throws {
        let rig = try await makeRepoRig(repos: ["/Users/me/Dev/My Repo"])
        await rig.svc.scan()
        _ = try await rig.svc.handle(action: "repo.push", params: pathParams("/Users/me/Dev/My Repo"))
        let call = try #require(rig.git.pushCalls.first)
        #expect(call.args == ["-C", "/Users/me/Dev/My Repo", "push"])
        #expect(call.timeout == .seconds(30))
        #expect(call.env["GIT_TERMINAL_PROMPT"] == "0")
        for a in call.args { #expect(a != "--force" && a != "-f" && a != "--force-with-lease" && !a.hasPrefix("+")) }
    }

    @Test func testPushOutputTruncatedTo4KB() async throws {
        let git = FakeGit()
        let big = String(repeating: "€", count: 3400)
        git.setPush(GitResult(status: 0, stdout: big, stderr: ""))
        let rig = try await makeRepoRig(repos: ["/r/a"], git: git)
        await rig.svc.scan()
        let data = try #require(try await rig.svc.handle(action: "repo.push", params: pathParams("/r/a")))
        let out = try JSONDecoder().decode(RepoPushResult.self, from: data).output
        #expect(out.utf8.count <= 4096)
        #expect(big.hasSuffix(out))
        #expect(!out.isEmpty && out.allSatisfy { $0 == "€" })
    }

    @Test func testPushOutputCombinesStdoutAndStderr() async throws {
        let git = FakeGit()
        git.setPush(GitResult(status: 0, stdout: "out\n", stderr: "To origin\n"))
        let rig = try await makeRepoRig(repos: ["/r/a"], git: git)
        await rig.svc.scan()
        let data = try #require(try await rig.svc.handle(action: "repo.push", params: pathParams("/r/a")))
        #expect(try JSONDecoder().decode(RepoPushResult.self, from: data).output == "out\nTo origin\n")
    }

    @Test func testPushNonZeroExitThrowsInternalWithOutput() async throws {
        let git = FakeGit()
        git.setPush(GitResult(status: 1, stdout: "", stderr: "! [rejected] main -> main (non-fast-forward)"))
        let rig = try await makeRepoRig(repos: ["/r/a"], git: git)
        await rig.svc.scan()
        let e = await expectRepoFailure(.internal) { _ = try await rig.svc.handle(action: "repo.push", params: pathParams("/r/a")) }
        #expect(e?.message.contains("rejected") == true)
    }

    @Test func testPushTriggersRescanOfThatRepo() async throws {
        let git = FakeGit()
        git.setStatus("/r/a", RepoFixtures.aheadBehind)
        let rig = try await makeRepoRig(repos: ["/r/a", "/r/b"], git: git)
        await rig.svc.scan()
        #expect(try await rig.rows().first { $0.name == "a" }?.ahead == 3)
        git.setStatus("/r/a", RepoFixtures.clean)
        _ = try await rig.svc.handle(action: "repo.push", params: pathParams("/r/a"))
        #expect(git.statusCalls(for: "/r/a").count == 2)
        #expect(git.statusCalls(for: "/r/b").count == 1)
        let rows = try await rig.rows()
        #expect(rows.first { $0.name == "a" }?.ahead == 0)
        #expect(rows.count == 2)
    }

    @Test func testOpenUsesSettingsOpenerWithPlaceholder() async throws {
        let rig = try await makeRepoRig(repos: ["/Users/me/Dev/My Repo"], settings: SettingsSlice(repoOpener: ["code", "--reuse-window", "{path}"]))
        await rig.svc.scan()
        let r = try await rig.svc.handle(action: "repo.open", params: pathParams("/Users/me/Dev/My Repo/"))
        #expect(r == Data("{}".utf8))
        #expect(rig.opener.calls == [["code", "--reuse-window", "/Users/me/Dev/My Repo"]])
    }

    @Test func testOpenFallsBackToTerminal() async throws {
        let rig = try await makeRepoRig(repos: ["/r/a"])
        await rig.svc.scan()
        rig.opener.queue(.success(127))
        _ = try await rig.svc.handle(action: "repo.open", params: pathParams("/r/a"))
        #expect(rig.opener.calls == [["code", "/r/a"], ["open", "-a", "Terminal", "/r/a"]])

        let empty = try await makeRepoRig(repos: ["/r/a"], settings: SettingsSlice(repoOpener: []))
        await empty.svc.scan()
        _ = try await empty.svc.handle(action: "repo.open", params: pathParams("/r/a"))
        #expect(empty.opener.calls == [["open", "-a", "Terminal", "/r/a"]])

        let throwing = try await makeRepoRig(repos: ["/r/a"])
        await throwing.svc.scan()
        throwing.opener.queue(.failure(FakeOpenError()))
        _ = try await throwing.svc.handle(action: "repo.open", params: pathParams("/r/a"))
        #expect(throwing.opener.calls.last == ["open", "-a", "Terminal", "/r/a"])
    }

    @Test func testOpenValidatesPathLikePush() async throws {
        let rig = try await makeRepoRig(repos: ["/r/a"])
        await rig.svc.scan()
        _ = await expectRepoFailure(.badRequest) { _ = try await rig.svc.handle(action: "repo.open", params: pathParams("/r/a/../b")) }
        _ = await expectRepoFailure(.denied) { _ = try await rig.svc.handle(action: "repo.open", params: pathParams("/etc")) }
        #expect(rig.opener.calls.isEmpty)
    }

    // MARK: live (temp repo only)

    @Test(.enabled(if: live)) func testLiveGitOnTempRepo() async throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let git = SystemGit()
        let env = ["GIT_TERMINAL_PROMPT": "0"]
        for args in [["-C", dir.path, "init", "-q"],
                     ["-C", dir.path, "-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false",
                      "commit", "--allow-empty", "-q", "-m", "x"]] {
            let r = try await git.run(args, env: env, timeout: .seconds(20))
            #expect(r.status == 0, "\(r.stderr)")
        }
        let hub = Hub(paths: try makeTestPaths())
        let svc = RepoService(git: git, enumerator: FakeEnumerator([dir.path]), opener: FakeRepoOpener(), settings: { SettingsSlice() })
        await svc.start(hub: hub, loop: false)
        await svc.scan()
        let env2 = try #require(await hub.snapshot()["repos"])
        let slice = try JSONDecoder().decode(ReposSlice.self, from: JSONEncoder().encode(try #require(env2.data)))
        let row = try #require(slice.rows.first)
        #expect(row.atRisk && !row.hasUpstream && row.uncommitted == 0)
    }
}

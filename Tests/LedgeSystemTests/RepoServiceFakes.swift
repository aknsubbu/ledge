import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeSystem

struct GitCall: Sendable { let args: [String]; let env: [String: String]; let timeout: Duration }

final class FakeGit: GitRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [GitCall] = []
    private var statusOutput: [String: String] = [:]
    private var hanging = Set<String>()
    private var _riskyConfig = Set<String>()
    private var holding = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var _inFlight = 0, _maxInFlight = 0, _finished = 0, _hangEntered = 0
    private var _notInstalled = false
    private var _push = GitResult(status: 0, stdout: "", stderr: "")

    var calls: [GitCall] { lock.withLock { _calls } }
    func statusCalls(for path: String? = nil) -> [GitCall] {
        calls.filter { c in c.args.contains("status") && (path == nil || c.args.firstIndex(of: "-C").flatMap { i in c.args.indices.contains(i + 1) ? c.args[i + 1] : nil } == path) }
    }
    var pushCalls: [GitCall] { calls.filter { $0.args.last == "push" } }
    var inFlight: Int { lock.withLock { _inFlight } }
    var maxInFlight: Int { lock.withLock { _maxInFlight } }
    var finished: Int { lock.withLock { _finished } }
    var hangEntered: Int { lock.withLock { _hangEntered } }

    func setStatus(_ path: String, _ porcelain: String) { lock.withLock { statusOutput[path] = porcelain } }
    func markRiskyConfig(_ path: String) { lock.withLock { _ = _riskyConfig.insert(path) } }
    func hang(_ path: String) { lock.withLock { _ = hanging.insert(path) } }
    func setNotInstalled() { lock.withLock { _notInstalled = true } }
    func setPush(_ r: GitResult) { lock.withLock { _push = r } }
    func hold() { lock.withLock { holding = true } }
    func release() {
        let w = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            holding = false
            defer { waiters = [] }
            return waiters
        }
        w.forEach { $0.resume() }
    }

    private func gate() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let now = lock.withLock { () -> Bool in
                if !holding { return true }
                waiters.append(c)
                return false
            }
            if now { c.resume() }
        }
    }

    func run(_ args: [String], env: [String: String], timeout: Duration) async throws -> GitResult {
        let path = args.firstIndex(of: "-C").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? ""
        let (missing, isHang) = lock.withLock { () -> (Bool, Bool) in
            _calls.append(GitCall(args: args, env: env, timeout: timeout))
            _inFlight += 1
            _maxInFlight = max(_maxInFlight, _inFlight)
            return (_notInstalled, hanging.contains(path))
        }
        defer { lock.withLock { _inFlight -= 1; _finished += 1 } }
        if missing { throw GitError.notInstalled }
        await gate()
        if isHang {
            lock.withLock { _hangEntered += 1 }
            while true { try await Task.sleep(for: .seconds(3600)) } // only cancellation ends this
        }
        if args.contains("--get-regexp") { let risky = lock.withLock { _riskyConfig.contains(path) }
            return GitResult(status: risky ? 0 : 1, stdout: risky ? "local\tfilter.x.clean\tcmd\n" : "", stderr: "") }
        if args.last == "push" { return lock.withLock { _push } }
        return GitResult(status: 0, stdout: lock.withLock { statusOutput[path] } ?? RepoFixtures.clean, stderr: "")
    }
}

final class FakeEnumerator: RepoEnumerating, @unchecked Sendable {
    private let lock = NSLock()
    private var _repos: [String]
    private var _roots: [String] = [], _depth = -1
    init(_ repos: [String]) { _repos = repos }
    var roots: [String] { lock.withLock { _roots } }
    var depth: Int { lock.withLock { _depth } }
    func set(_ r: [String]) { lock.withLock { _repos = r } }
    func findRepos(roots: [String], maxDepth: Int) -> [String] {
        lock.withLock { _roots = roots; _depth = maxDepth; return _repos }
    }
}

struct FakeOpenError: Error {}

final class FakeRepoOpener: RepoOpening, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [[String]] = []
    private var results: [Result<Int32, Error>] = []
    var calls: [[String]] { lock.withLock { _calls } }
    func queue(_ r: Result<Int32, Error>...) { lock.withLock { results = r } }
    func run(argv: [String]) async throws -> Int32 {
        try lock.withLock { () -> Int32 in
            _calls.append(argv)
            return try (results.isEmpty ? .success(0) : results.removeFirst()).get()
        }
    }
}

final class RepoSettingsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var s: SettingsSlice
    init(_ s: SettingsSlice = SettingsSlice()) { self.s = s }
    var value: SettingsSlice { lock.withLock { s } }
}

let repoBaseEpoch = 1_700_000_000

struct RepoRig {
    let svc: RepoService
    let hub: Hub
    let clock: ManualClock
    let git: FakeGit
    let enumerator: FakeEnumerator
    let opener: FakeRepoOpener

    func slice() async throws -> (status: SliceStatus, slice: ReposSlice?, message: String?) {
        guard let env = await hub.snapshot()["repos"] else { throw LedgeError(code: .notFound, message: "no repos slice") }
        guard let data = env.data else { return (env.status, nil, env.message) }
        return (env.status, try JSONDecoder().decode(ReposSlice.self, from: JSONEncoder().encode(data)), env.message)
    }
    func rows() async throws -> [RepoRow] { try await slice().slice?.rows ?? [] }
}

func makeRepoRig(
    repos: [String], settings: SettingsSlice = SettingsSlice(), git: FakeGit = FakeGit(), loop: Bool = false
) async throws -> RepoRig {
    let hub = Hub(paths: try makeTestPaths())
    let clock = ManualClock(start: Date(timeIntervalSince1970: Double(repoBaseEpoch)))
    let enumerator = FakeEnumerator(repos)
    let opener = FakeRepoOpener()
    let box = RepoSettingsBox(settings)
    let svc = RepoService(git: git, enumerator: enumerator, opener: opener, clock: clock, settings: { box.value })
    await svc.start(hub: hub, loop: loop)
    return RepoRig(svc: svc, hub: hub, clock: clock, git: git, enumerator: enumerator, opener: opener)
}

/// Bounded wait on a condition (real time only as a safety net; fails instead of hanging).
func repoWait(_ what: String, _ cond: @escaping @Sendable () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(10)
    while !cond() {
        if ContinuousClock.now > deadline { return false }
        try? await Task.sleep(for: .milliseconds(1))
    }
    return true
}

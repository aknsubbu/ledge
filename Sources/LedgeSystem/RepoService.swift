import Foundation
import LedgeCore
import LedgeProto

/// `repos` slice (git status of every repo under the scan roots, every 30 s) and `repo.open|push`.
/// Commands only ever come from settings and fixed argv, never from request params; paths must be a scanned repo.
public final class RepoService: LedgeService, @unchecked Sendable {
    public let name = "repo"

    private enum Outcome { case row(RepoRow), timedOut, failed, notInstalled }

    private static let interval: Duration = .seconds(30)
    private static let perRepoTimeout: Duration = .seconds(5)
    private static let pushTimeout: Duration = .seconds(30)
    private static let maxConcurrent = 4
    private static let maxDepth = 2
    private static let maxOutputBytes = 4096
    private static let gitEnv = ["GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "GIT_ATTR_NOSYSTEM": "1"]
    /// Status and probe only; `push` needs transports. A repo-local `protocol.<name>.allow` outranks
    /// `-c protocol.allow=never`, so only the environment variable closes every transport.
    private static let statusEnv = gitEnv.merging(["GIT_ALLOW_PROTOCOL": "", "GIT_NO_LAZY_FETCH": "1"]) { $1 }
    private static let riskyLocalConfig = "^(filter\\.|include\\.|includeif\\.|lfs\\.extension\\.|lfs\\.customtransfer\\.)"

    private let git: any GitRunning
    private let enumerator: any RepoEnumerating
    private let opener: any RepoOpening
    private let clock: any LedgeClock
    private let settingsOverride: (@Sendable () async -> SettingsSlice)?

    private let lock = NSLock()
    private var hub: Hub?
    private var task: Task<Void, Never>?
    private var rows: [RepoRow] = []
    private var scannedAt = 0
    private var scanned = Set<String>()
    private var message: String?
    private var scanning = false
    private var rerun = false

    public convenience init() {
        self.init(git: SystemGit(), enumerator: FileRepoEnumerator(), opener: SystemRepoOpener())
    }

    init(
        git: any GitRunning, enumerator: any RepoEnumerating, opener: any RepoOpening,
        clock: any LedgeClock = SystemClock(), settings: (@Sendable () async -> SettingsSlice)? = nil
    ) {
        self.git = git; self.enumerator = enumerator; self.opener = opener; self.clock = clock
        self.settingsOverride = settings
    }

    public func start(hub: Hub) async { await start(hub: hub, loop: true) }

    func start(hub: Hub, loop: Bool) async {
        lock.withLock { self.hub = hub }
        guard loop else { return }
        let t = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.scan()
                do { try await self.clock.sleep(for: Self.interval) } catch { return }
            }
        }
        lock.withLock { task = t }
    }

    public func stop() async {
        let t = lock.withLock { () -> Task<Void, Never>? in
            defer { task = nil }
            return task
        }
        t?.cancel()
    }

    private func currentSettings() async -> SettingsSlice {
        if let settingsOverride { return await settingsOverride() }
        if let hub = lock.withLock({ hub }) { return await hub.settings() }
        return SettingsSlice()
    }

    // MARK: scanning

    /// A request made while a scan is running returns at once; one more scan runs after the current one.
    func scan() async {
        let mine = lock.withLock { () -> Bool in
            if scanning { rerun = true; return false }
            scanning = true
            return true
        }
        guard mine else { return }
        while true {
            lock.withLock { rerun = false }
            await scanOnce()
            if lock.withLock({ () -> Bool in
                if rerun { return false }
                scanning = false
                return true
            }) { return }
        }
    }

    private func scanOnce() async {
        guard let hub = lock.withLock({ self.hub }) else { return }
        let roots = await currentSettings().scanRoots.map { expandTilde($0) }
        var seen = Set<String>()
        let repos = enumerator.findRepos(roots: roots, maxDepth: Self.maxDepth).map(RepoPath.canonical).filter { seen.insert($0).inserted }

        var found: [RepoRow] = []
        var timedOut = 0
        var missing = false
        await withTaskGroup(of: Outcome.self) { group in
            var next = repos.makeIterator()
            func addNext() -> Bool {
                guard !missing, let path = next.next() else { return false }
                group.addTask { await self.status(of: path) }
                return true
            }
            for _ in 0..<Self.maxConcurrent { if !addNext() { break } }
            while let outcome = await group.next() {
                switch outcome {
                case .row(let r): found.append(r)
                case .timedOut: timedOut += 1
                case .notInstalled: missing = true; group.cancelAll()
                case .failed: break
                }
                _ = addNext()
            }
        }
        if missing {
            lock.withLock { rows = []; message = "Git not found" }
            await hub.publish("repos", status: .unavailable, message: "Git not found", data: ReposSlice?.none)
            return
        }
        let note = timedOut > 0 ? "\(timedOut) repo\(timedOut == 1 ? "" : "s") timed out" : nil
        lock.withLock { rows = Self.sorted(found); scanned = Set(found.map(\.path)); message = note; scannedAt = Int(clock.now().timeIntervalSince1970) }
        await publishCurrent(hub)
    }

    private static func sorted(_ rows: [RepoRow]) -> [RepoRow] {
        rows.sorted {
            if $0.atRisk != $1.atRisk { return $0.atRisk }
            let c = $0.name.caseInsensitiveCompare($1.name)
            return c == .orderedSame ? $0.path < $1.path : c == .orderedAscending
        }
    }

    private func publishCurrent(_ hub: Hub) async {
        let (slice, note) = lock.withLock { (ReposSlice(scannedAt: scannedAt, rows: rows), message) }
        await hub.publish("repos", status: .ok, message: note, data: slice)
    }

    private func status(of path: String) async -> Outcome {
        do {
            // Background scans run on untrusted clones: neutralise repo-local settings that can execute programs.
            let args = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
                        "-c", "core.untrackedCache=false", "-c", "protocol.allow=never",
                        "-c", "core.attributesFile=/dev/null",
                        "--no-optional-locks", "-C", path,
                        "status", "--porcelain=v2", "--branch", "--untracked-files=normal", "--ignore-submodules=all"]
            // Filter drivers (clean/smudge) and includes in repo-local config can still run programs or pull
            // in other config, and -c cannot disable unknown names. Skip any repo that defines them.
            let probe = try await withTimeout(Self.perRepoTimeout) {
                try await self.git.run(["-C", path, "config", "--show-scope", "--get-regexp", Self.riskyLocalConfig],
                                       env: Self.statusEnv, timeout: Self.perRepoTimeout)
            }
            // 1 = no match anywhere. 0 = matches: fine if all are user-level (e.g. git-lfs in global config), risky if
            // any comes from the repo (local or worktree scope). Anything else = unreadable.
            switch probe.status {
            case 1: break
            case 0:
                let fromRepo = probe.stdout.split(separator: "\n").contains { $0.hasPrefix("local") || $0.hasPrefix("worktree") }
                if fromRepo { return .failed }
            default: return .failed
            }
            let r = try await withTimeout(Self.perRepoTimeout) {
                try await self.git.run(args, env: Self.statusEnv, timeout: Self.perRepoTimeout)
            }
            guard r.status == 0 else { return .failed }
            let s = PorcelainV2.parse(r.stdout)
            return .row(RepoRow(
                path: path, name: (path as NSString).lastPathComponent, branch: s.branch, uncommitted: s.uncommitted,
                ahead: s.ahead, behind: s.behind, hasUpstream: s.hasUpstream, atRisk: s.atRisk
            ))
        } catch GitError.notInstalled {
            return .notInstalled
        } catch GitError.timeout {
            return .timedOut
        } catch {
            return .failed
        }
    }

    private func withTimeout<T: Sendable>(_ limit: Duration, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await op() }
            group.addTask { [clock] in try await clock.sleep(for: limit); return nil }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            if let value = first { return value }
            throw GitError.timeout
        }
    }

    /// Re-reads one repo (after a push) and republishes without a full scan.
    private func rescan(_ path: String) async {
        guard let hub = lock.withLock({ self.hub }), case .row(let row) = await status(of: path) else { return }
        lock.withLock { rows = Self.sorted(rows.filter { $0.path != path } + [row]) }
        await publishCurrent(hub)
    }

    // MARK: actions

    public func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "repo.open": return try await open(path: try validatedPath(params))
        case "repo.push": return try await push(path: try validatedPath(params))
        default: return nil
        }
    }

    /// Absolute, no `..`, and equal (after symlink resolution) to a repo of the last scan; no prefix matching.
    private func validatedPath(_ params: Data) throws -> String {
        guard let req = try? JSONDecoder().decode(RepoPathParams.self, from: params),
              req.path.hasPrefix("/"), !req.path.split(separator: "/").contains("..") else {
            throw LedgeError(code: .badRequest, message: "invalid repo path")
        }
        let path = RepoPath.canonical(req.path)
        guard lock.withLock({ scanned.contains(path) }) else { throw LedgeError(code: .denied, message: "not a scanned repository") }
        return path
    }

    private func open(path: String) async throws -> Data {
        let argv = await currentSettings().repoOpener.map { $0.replacingOccurrences(of: "{path}", with: path) }
        let status = argv.isEmpty ? 127 : ((try? await opener.run(argv: argv)) ?? 127)
        if status == 127 {
            do { _ = try await opener.run(argv: ["open", "-a", "Terminal", path]) } catch {
                throw LedgeError(code: .unavailable, message: "could not open the repository")
            }
        }
        return Data("{}".utf8)
    }

    private func push(path: String) async throws -> Data {
        let r: GitResult
        do {
            r = try await git.run(["-C", path, "push"], env: Self.gitEnv, timeout: Self.pushTimeout)
        } catch GitError.notInstalled {
            throw LedgeError(code: .unavailable, message: "Git not found")
        } catch GitError.timeout {
            throw LedgeError(code: .internal, message: "push timed out")
        } catch {
            throw LedgeError(code: .internal, message: "push failed")
        }
        let output = RepoOutput.truncateTail(r.stdout + r.stderr, maxBytes: Self.maxOutputBytes)
        guard r.status == 0 else { throw LedgeError(code: .internal, message: output.isEmpty ? "push failed" : output) }
        await rescan(path)
        return try JSONEncoder().encode(RepoPushResult(output: output))
    }
}

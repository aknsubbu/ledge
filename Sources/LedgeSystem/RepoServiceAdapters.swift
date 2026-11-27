import Foundation
import LedgeCore

// Every OS access of the repo scanner sits behind one of these protocols (plan: W2 test seam conventions).

struct GitResult: Sendable, Equatable {
    var status: Int32
    var stdout: String
    var stderr: String
}

enum GitError: Error, Equatable { case notInstalled, timeout }

protocol GitRunning: Sendable {
    func run(_ args: [String], env: [String: String], timeout: Duration) async throws -> GitResult
}

protocol RepoEnumerating: Sendable {
    func findRepos(roots: [String], maxDepth: Int) -> [String]
}

protocol RepoOpening: Sendable {
    func run(argv: [String]) async throws -> Int32
}

private func seconds(_ d: Duration) -> TimeInterval {
    let c = d.components
    return Double(c.seconds) + Double(c.attoseconds) / 1e18
}

/// Resolves a real git binary (never the `/usr/bin/git` shim without developer tools: it pops the Xcode install
/// dialog) and runs it through `/usr/bin/env` so the environment can be extended with argv only, no shell.
final class SystemGit: GitRunning, @unchecked Sendable {
    private let runner: any CommandRunning
    private let lock = NSLock()
    private var resolved: String?

    init(runner: any CommandRunning = ProcessCommandRunner()) { self.runner = runner }

    private func resolveGit() async -> String? {
        if let cached = lock.withLock({ resolved }) { return cached }
        let fm = FileManager.default
        var found = ["/opt/homebrew/bin/git", "/usr/local/bin/git"].first { fm.isExecutableFile(atPath: $0) }
        if found == nil, fm.isExecutableFile(atPath: "/usr/bin/git"),
           let r = try? await runner.run("/usr/bin/xcode-select", ["-p"], timeout: 3), r.status == 0 {
            found = "/usr/bin/git"
        }
        if let found { lock.withLock { resolved = found } }
        return found
    }

    func run(_ args: [String], env: [String: String], timeout: Duration) async throws -> GitResult {
        guard let git = await resolveGit() else { throw GitError.notInstalled }
        let assignments = env.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        do {
            let r = try await runner.run("/usr/bin/env", assignments + [git] + args, timeout: seconds(timeout))
            return GitResult(status: r.status, stdout: String(decoding: r.stdout, as: UTF8.self), stderr: String(decoding: r.stderr, as: UTF8.self))
        } catch CommandError.timedOut {
            throw GitError.timeout
        } catch CommandError.launchFailed {
            throw GitError.notInstalled
        }
    }
}

struct FileRepoEnumerator: RepoEnumerating {
    private static let skipped: Set<String> = ["node_modules", ".build", ".git", "Pods"]

    func findRepos(roots: [String], maxDepth: Int) -> [String] {
        var found: [String] = []
        for root in roots { visit(root, depth: 0, maxDepth: maxDepth, into: &found) }
        return found
    }

    private func isRealDirectory(_ path: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeDirectory
    }

    private func visit(_ dir: String, depth: Int, maxDepth: Int, into found: inout [String]) {
        guard isRealDirectory(dir) else { return }
        if FileManager.default.fileExists(atPath: dir + "/.git") { found.append(dir); return }
        guard depth < maxDepth, let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        for name in names.sorted() where !Self.skipped.contains(name) {
            visit(dir + "/" + name, depth: depth + 1, maxDepth: maxDepth, into: &found)
        }
    }
}

/// A GUI app's PATH lacks the dirs where `code` and friends live, so bare names are resolved here.
struct SystemRepoOpener: RepoOpening {
    var runner: any CommandRunning = ProcessCommandRunner()
    private static let extraPath = "/opt/homebrew/bin:/usr/local/bin:/Applications/Visual Studio Code.app/Contents/Resources/app/bin"

    func run(argv: [String]) async throws -> Int32 {
        guard let first = argv.first, let exe = resolve(first) else { return 127 }
        do {
            return try await runner.run(exe, Array(argv.dropFirst()), timeout: 10).status
        } catch CommandError.timedOut {
            return 0 // the opener launched and is still running
        } catch {
            return 127
        }
    }

    private func resolve(_ name: String) -> String? {
        if name.contains("/") { return FileManager.default.isExecutableFile(atPath: name) ? name : nil }
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "") + ":" + Self.extraPath
        return path.split(separator: ":").map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

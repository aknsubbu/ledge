import Foundation

public protocol GitRootResolving: Sendable {
    func resolve(cwd: String) -> (root: String, branch: String?)?
}

/// Walks up to `.git` and reads `HEAD`; never runs `git`. The location of `.git` is cached per cwd, `HEAD` is re-read
/// each call (one tiny file) so a checkout shows up.
public final class GitRootResolver: GitRootResolving, @unchecked Sendable {
    private let lock = NSLock()
    private var cache: [String: (root: String, head: String)] = [:]

    public init() {}

    public func resolve(cwd: String) -> (root: String, branch: String?)? {
        guard !cwd.isEmpty else { return nil }
        let hit = lock.withLock { cache[cwd] } ?? locate(cwd)
        guard let hit else { return nil }
        lock.withLock { cache[cwd] = hit }
        return (hit.root, branch(headPath: hit.head))
    }

    private func locate(_ cwd: String) -> (root: String, head: String)? {
        let fm = FileManager.default
        var dir = URL(fileURLWithPath: cwd, isDirectory: true).standardizedFileURL
        for _ in 0..<64 {
            let git = dir.appendingPathComponent(".git")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: git.path, isDirectory: &isDir) {
                if isDir.boolValue { return (dir.path, git.appendingPathComponent("HEAD").path) }
                if let text = try? String(contentsOf: git, encoding: .utf8), text.hasPrefix("gitdir:") {
                    let target = text.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
                    let gitDir = target.hasPrefix("/") ? URL(fileURLWithPath: target) : dir.appendingPathComponent(target)
                    return (dir.path, gitDir.appendingPathComponent("HEAD").path)
                }
                return nil
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { return nil }
            dir = parent
        }
        return nil
    }

    private func branch(headPath: String) -> String? {
        guard let head = try? String(contentsOfFile: headPath, encoding: .utf8) else { return nil }
        let line = head.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "ref: refs/heads/"
        return line.hasPrefix(prefix) ? String(line.dropFirst(prefix.count)) : nil
    }
}

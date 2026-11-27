import Foundation

struct RepoStatus: Equatable, Sendable {
    var branch: String?
    var uncommitted = 0
    var ahead = 0
    var behind = 0
    var hasUpstream = false
    var hasCommits = true

    var atRisk: Bool { uncommitted > 0 || ahead > 0 || (!hasUpstream && hasCommits) }
}

/// `git status --porcelain=v2 --branch`.
enum PorcelainV2 {
    static func parse(_ text: String) -> RepoStatus {
        var s = RepoStatus()
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("# ") {
                let parts = line.dropFirst(2).split(separator: " ", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                switch parts[0] {
                case "branch.oid": s.hasCommits = parts[1] != "(initial)"
                case "branch.head": s.branch = parts[1] == "(detached)" ? nil : parts[1]
                case "branch.upstream": s.hasUpstream = true
                case "branch.ab":
                    for token in parts[1].split(separator: " ") {
                        guard let n = Int(token.dropFirst()) else { continue }
                        if token.hasPrefix("+") { s.ahead = n } else if token.hasPrefix("-") { s.behind = n }
                    }
                default: break
                }
            } else if let c = line.first, "12u?".contains(c), line.dropFirst().first == " " {
                s.uncommitted += 1 // changed, renamed/copied, unmerged and untracked entries each count once
            }
        }
        return s
    }
}

enum RepoPath {
    /// Symlinks resolved, `.`/trailing slash normalised. Both scanned repos and request paths go through this.
    static func canonical(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
}

enum RepoOutput {
    /// Keeps the last `maxBytes` bytes without splitting a UTF-8 character.
    static func truncateTail(_ text: String, maxBytes: Int) -> String {
        let bytes = Array(text.utf8)
        guard bytes.count > maxBytes else { return text }
        var tail = bytes.suffix(maxBytes)
        while let first = tail.first, first & 0xC0 == 0x80 { tail = tail.dropFirst() }
        return String(decoding: tail, as: UTF8.self)
    }
}

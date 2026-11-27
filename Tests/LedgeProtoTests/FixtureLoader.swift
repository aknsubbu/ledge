import Foundation

/// Locates `contracts/fixtures` relative to this source file so tests run from any cwd.
enum FixtureLoader {
    static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }   // Tests/LedgeProtoTests/<file> -> repo root
        return url
    }()
    static let fixtures = repoRoot.appendingPathComponent("contracts/fixtures")

    static let allowedNonJSON: Set<String> = ["README.md", ".gitkeep", ".DS_Store"]

    /// Non-JSON files anywhere under `contracts/fixtures` or `contracts/negative` (must be empty).
    static func strayFiles() -> [String] {
        var out: [String] = []
        for root in [fixtures, fixtures.deletingLastPathComponent().appendingPathComponent("negative")] {
            guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            for case let url as URL in en {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
                if url.pathExtension != "json" && !allowedNonJSON.contains(url.lastPathComponent) { out.append(url.path) }
            }
        }
        return out
    }

    static let negative = fixtures.deletingLastPathComponent().appendingPathComponent("negative")

    /// Every `.json` file under `contracts/fixtures/<sub>`, sorted, as (path relative to fixtures, bytes).
    static func files(_ sub: String) throws -> [(path: String, data: Data)] { try list(fixtures, sub) }
    /// Same for `contracts/negative/<sub>` (documents that MUST be rejected).
    static func negativeFiles(_ sub: String) throws -> [(path: String, data: Data)] { try list(negative, sub) }

    private static func list(_ base: URL, _ sub: String) throws -> [(path: String, data: Data)] {
        let dir = base.appendingPathComponent(sub)
        guard let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
        var out: [(String, Data)] = []
        for case let url as URL in en where url.pathExtension == "json" {
            out.append((String(url.path.dropFirst(base.path.count + 1)), try Data(contentsOf: url)))
        }
        return out.sorted { $0.0 < $1.0 }
    }
}

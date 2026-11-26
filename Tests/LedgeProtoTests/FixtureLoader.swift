import Foundation

/// Locates `contracts/fixtures` relative to this source file so tests run from any cwd.
enum FixtureLoader {
    static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }   // Tests/LedgeProtoTests/<file> -> repo root
        return url
    }()
    static let fixtures = repoRoot.appendingPathComponent("contracts/fixtures")

    /// Every `.json` file under `contracts/fixtures/<sub>`, sorted, as (relative path, bytes).
    static func files(_ sub: String) throws -> [(path: String, data: Data)] {
        let dir = fixtures.appendingPathComponent(sub)
        guard let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
        var out: [(String, Data)] = []
        for case let url as URL in en where url.pathExtension == "json" {
            let rel = String(url.path.dropFirst(fixtures.path.count + 1))
            out.append((rel, try Data(contentsOf: url)))
        }
        return out.sorted { $0.0 < $1.0 }
    }
}

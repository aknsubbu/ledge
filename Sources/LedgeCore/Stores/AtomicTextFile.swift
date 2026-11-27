import Foundation

/// Plain-text file written atomically (temp file + rename in the same directory).
enum AtomicTextFile {
    static func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
    }
}

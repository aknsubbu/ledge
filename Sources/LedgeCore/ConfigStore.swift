import Foundation

/// Atomic JSON files in one directory (temp file + rename). A corrupt file is moved aside to
/// `<name>.corrupt-<unix ts>` and the caller's default is returned, so a bad file never blocks launch.
public struct ConfigStore: Sendable {
    public let directory: URL
    private let beforeRename: (@Sendable () throws -> Void)?

    /// `beforeRename` is a test seam: it runs after the temp file is fully written and before the
    /// rename, so a throw there simulates a crash at the worst moment.
    public init(directory: URL, beforeRename: (@Sendable () throws -> Void)? = nil) {
        self.directory = directory
        self.beforeRename = beforeRename
    }

    public func read<T: Decodable>(_ file: String, default fallback: @autoclosure () -> T) -> T {
        let url = directory.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url) else { return fallback() }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            let backup = directory.appendingPathComponent("\(file).corrupt-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: url, to: backup)
            return fallback()
        }
    }

    public func write<T: Encodable>(_ value: T, to file: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(value)
        let target = directory.appendingPathComponent(file)
        let temp = directory.appendingPathComponent(".\(file).tmp-\(UInt32.random(in: 0...UInt32.max))")
        do {
            try data.write(to: temp)
            try beforeRename?()
            _ = try fm.replaceItemAt(target, withItemAt: temp)
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }
}

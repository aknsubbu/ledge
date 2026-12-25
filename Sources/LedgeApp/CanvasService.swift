import Darwin
import Foundation
import LedgeCore
import LedgeProto

/// Saves canvas images inside the same private directory used by Claude image injection.
public actor CanvasService: LedgeService {
    public nonisolated let name = "canvas"
    private let clock: any LedgeClock
    private let maxBytes: Int
    private let keep: Int
    private var directory: URL?

    public init(clock: any LedgeClock = SystemClock(), maxBytes: Int = CanvasPNG.maxBytes, keep: Int = 20) {
        self.clock = clock
        self.maxBytes = max(0, maxBytes)
        self.keep = max(1, keep)
    }

    public func start(hub: Hub) async { directory = hub.paths.canvas }
    public func stop() async { directory = nil }

    public func handle(action: String, params: Data) async throws -> Data? {
        guard action == "canvas.save" else { return nil }
        guard let directory else { throw LedgeError(code: .unavailable, message: "canvas storage is unavailable") }
        guard let request = try? JSONDecoder().decode(CanvasSaveParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "expected a base64 PNG")
        }
        let bytes = try CanvasPNG.decode(request.pngBase64, maxBytes: maxBytes)

        do {
            let path = try save(bytes, in: directory)
            return try JSONEncoder().encode(CanvasSaveResult(path: path.path))
        } catch {
            throw LedgeError(code: .internal, message: "could not save canvas image")
        }
    }

    private func save(_ bytes: Data, in directory: URL) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let existing = try files.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ).compactMap { url -> (stamp: Int64, url: URL)? in
            guard url.pathExtension == "png",
                  let stamp = Int64(url.deletingPathExtension().lastPathComponent),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
            return (stamp, url)
        }.sorted { $0.stamp > $1.stamp }

        let now = Int64(clock.now().timeIntervalSince1970 * 1000)
        let newest = existing.first?.stamp ?? (now - 1)
        guard newest < Int64.max else { throw CocoaError(.fileWriteFileExists) }
        var stamp = max(now, newest + 1)

        // Create a mode-0600 staging file, then publish it without replacing a same-name entry.
        let staging = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        guard files.createFile(atPath: staging.path, contents: bytes, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? files.removeItem(at: staging) }
        while true {
            let output = directory.appendingPathComponent("\(stamp).png")
            if link(staging.path, output.path) == 0 {
                for old in existing.dropFirst(keep - 1) { try? files.removeItem(at: old.url) }
                return output
            }
            guard errno == EEXIST, stamp < Int64.max else { throw CocoaError(.fileWriteUnknown) }
            stamp += 1
        }
    }
}

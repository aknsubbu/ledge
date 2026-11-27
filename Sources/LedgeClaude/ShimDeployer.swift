import Foundation
import CryptoKit
import LedgeCore

func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// Copies the bundled shims (`Contents/Helpers/{ledge-hook,ledge-statusline}`) into `Paths.binDir` so the paths written
/// into Claude's settings stay stable across app updates. Never overwrites in place: a rewritten signed binary would be
/// SIGKILLed on its next exec. A changed shim is replaced via temp file + rename, then exec'd once with `--selftest`
/// so its slow first run (25 to 80 ms, S5) is not paid by the user's first hook.
public final class ShimDeployer: @unchecked Sendable {
    public static let shimNames = ["ledge-hook", "ledge-statusline"]

    private let binDir: URL
    private let helpersDir: URL?
    private let runner: CommandRunning
    private let logger: LedgeLogging

    public init(binDir: URL, helpersDir: URL?, runner: CommandRunning = ProcessCommandRunner(), logger: LedgeLogging = NullLogger()) {
        self.binDir = binDir
        self.helpersDir = helpersDir
        self.runner = runner
        self.logger = logger
    }

    /// `Contents/Helpers` of the running app bundle, or nil for a dev `swift run`.
    public convenience init(paths: Paths, logger: LedgeLogging = NullLogger()) {
        let bundle = Bundle.main.bundleURL
        let helpers = bundle.pathExtension == "app" ? bundle.appendingPathComponent("Contents/Helpers", isDirectory: true) : nil
        self.init(binDir: paths.binDir, helpersDir: helpers, logger: logger)
    }

    public func deploy() async throws {
        guard let helpersDir else {
            logger.log(.info, "shim deploy skipped: not running from an app bundle")
            return
        }
        let fm = FileManager.default
        var copied: [URL] = []
        for name in Self.shimNames {
            let src = helpersDir.appendingPathComponent(name)
            guard let data = fm.contents(atPath: src.path) else {
                logger.log(.warn, "shim deploy: \(name) missing from bundle")
                continue
            }
            let dest = binDir.appendingPathComponent(name)
            if let existing = fm.contents(atPath: dest.path), sha256Hex(existing) == sha256Hex(data) { continue }
            if !fm.fileExists(atPath: binDir.path) {
                try fm.createDirectory(at: binDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
                chmod(binDir.path, 0o755)   // umask may have narrowed it
            }
            let tmp = binDir.appendingPathComponent(".\(name).tmp-\(UUID().uuidString)")
            do {
                guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o700]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                guard chmod(tmp.path, 0o755) == 0, rename(tmp.path, dest.path) == 0 else {
                    throw LedgeError(code: .internal, message: "Could not install \(name) into \(binDir.path)")
                }
            } catch {
                try? fm.removeItem(at: tmp)
                throw error
            }
            copied.append(dest)
        }
        for dest in copied {
            // `env -i`: no HOME or LEDGE_HOME, so the shim cannot find the user's saved statusLine and runs nothing of theirs.
            do { _ = try await runner.run("/usr/bin/env", ["-i", dest.path, "--selftest"], timeout: 3) }
            catch { logger.log(.warn, "shim selftest failed for \(dest.lastPathComponent)") }
        }
    }
}

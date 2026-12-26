import Foundation
import CryptoKit
import Security
import LedgeProto
import LedgeCore

public struct Device: Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public let scope: DeviceScope
    public let pairedAt: Int
    public var lastSeenAt: Int?
    public var lastIp: String?

    public init(id: String, name: String, scope: DeviceScope, pairedAt: Int, lastSeenAt: Int? = nil, lastIp: String? = nil) {
        self.id = id
        self.name = name
        self.scope = scope
        self.pairedAt = pairedAt
        self.lastSeenAt = lastSeenAt
        self.lastIp = lastIp
    }
}

/// Thread-safe, `0600`-persisted store of paired LAN devices. Only `SHA-256(token)` is persisted.
public final class DeviceStore: @unchecked Sendable {
    private struct StoredDevice: Codable {
        var id: String
        var name: String
        var scope: DeviceScope
        var pairedAt: Int
        var lastSeenAt: Int?
        var lastIp: String?
        var tokenHash: String
        /// Whether the sign-in was handed over an encrypted connection; absent in files written before this was kept.
        var overHTTPS: Bool?

        var device: Device {
            Device(id: id, name: name, scope: scope, pairedAt: pairedAt, lastSeenAt: lastSeenAt, lastIp: lastIp)
        }
    }

    private let lock = NSLock()
    private let file: URL
    private let clock: LedgeClock
    private let onRevoke: @Sendable (String) -> Void
    private let equalsFn: @Sendable (String, String) -> Bool
    private let onWrite: (@Sendable () -> Void)?
    private var records: [StoredDevice]

    public init(
        file: URL,
        clock: LedgeClock = SystemClock(),
        onRevoke: @escaping @Sendable (String) -> Void = { _ in },
        equals: (@Sendable (String, String) -> Bool)? = nil,
        onWrite: (@Sendable () -> Void)? = nil
    ) {
        self.file = file
        self.clock = clock
        self.onRevoke = onRevoke
        self.equalsFn = equals ?? { constantTimeEquals($0, $1) }
        self.onWrite = onWrite
        self.records = Self.load(from: file, clock: clock)
    }

    public var all: [Device] {
        lock.withLock { records.map(\.device) }
    }

    public func add(name: String, scope: DeviceScope, overHTTPS: Bool = false) throws -> (device: Device, token: String) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "Device" : cleanName
        let token = try Self.randomHex(byteCount: 32)
        let id = "dev-\(try Self.randomHex(byteCount: 3))"
        let hash = Self.sha256Hex(token)
        let now = Int(clock.now().timeIntervalSince1970)

        let record = StoredDevice(
            id: id, name: finalName, scope: scope, pairedAt: now,
            lastSeenAt: nil, lastIp: nil, tokenHash: hash, overHTTPS: overHTTPS
        )
        try lock.withLock {
            records.append(record)
            try persistLocked()
        }
        return (record.device, token)
    }

    /// Constant-time linear scan over every stored device hash so timing does not leak match position.
    /// Over HTTPS, a sign-in that was handed over in the clear is refused: it may have been copied.
    public func lookup(token: String, overHTTPS: Bool = false) -> Device? {
        let candidateHash = Self.sha256Hex(token)
        return lock.withLock {
            var match: Device?
            for record in records {
                if equalsFn(record.tokenHash, candidateHash), !overHTTPS || record.overHTTPS == true {
                    match = record.device
                }
            }
            return match
        }
    }

    public func revoke(id: String) throws {
        try lock.withLock {
            guard let idx = records.firstIndex(where: { $0.id == id }) else {
                throw LedgeError(code: .notFound, message: "device not found")
            }
            records.remove(at: idx)
            try persistLocked()
        }
        onRevoke(id)
    }

    /// All or nothing: if the empty list cannot be saved, every device stays.
    public func revokeAll() throws -> [String] {
        let ids = try lock.withLock {
            let previous = records
            records = []
            do {
                try persistLocked()
            } catch {
                records = previous
                throw error
            }
            return previous.map(\.id)
        }
        ids.forEach(onRevoke)
        return ids
    }

    public func rename(id: String, name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LedgeError(code: .badRequest, message: "device name cannot be empty")
        }
        try lock.withLock {
            guard let idx = records.firstIndex(where: { $0.id == id }) else {
                throw LedgeError(code: .notFound, message: "device not found")
            }
            records[idx].name = trimmed
            try persistLocked()
        }
    }

    /// Updates `lastSeenAt`/`lastIp` at most once per 60 seconds per device to avoid disk churn.
    public func touch(id: String, ip: String) {
        let now = Int(clock.now().timeIntervalSince1970)
        lock.withLock {
            guard let idx = records.firstIndex(where: { $0.id == id }) else { return }
            if let prev = records[idx].lastSeenAt, now - prev < 60 { return }
            records[idx].lastSeenAt = now
            records[idx].lastIp = ip
            try? persistLocked()
        }
    }

    private func persistLocked() throws {
        let fm = FileManager.default
        let dir = file.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(records)
        let temp = dir.appendingPathComponent(".\(file.lastPathComponent).tmp-\(UInt32.random(in: 0...UInt32.max))")

        let fd = open(temp.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard fd >= 0 else {
            throw LedgeError(code: .internal, message: "cannot write devices file")
        }
        let written = data.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress, !raw.isEmpty else { return 0 }
            var total = 0
            while total < raw.count {
                let n = Darwin.write(fd, base + total, raw.count - total)
                if n <= 0 { return -1 }
                total += n
            }
            return total
        }
        Darwin.close(fd)

        guard written == data.count else {
            try? fm.removeItem(at: temp)
            throw LedgeError(code: .internal, message: "cannot write devices file")
        }
        do {
            _ = try fm.replaceItemAt(file, withItemAt: temp)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            onWrite?()
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    private static func load(from file: URL, clock: LedgeClock) -> [StoredDevice] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        do {
            return try JSONDecoder().decode([StoredDevice].self, from: data)
        } catch {
            let dir = file.deletingLastPathComponent()
            let ts = Int(clock.now().timeIntervalSince1970)
            let backup = dir.appendingPathComponent("\(file.lastPathComponent).corrupt-\(ts)")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.moveItem(at: file, to: backup)
            return []
        }
    }

    static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func randomHex(byteCount: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw LedgeError(code: .internal, message: "random generation failed")
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

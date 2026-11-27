import Foundation
import Security

/// The loopback bearer token: 32 random bytes as 64 hex characters in `tokenFile` (mode 0600), created once.
public enum TokenStore {
    public static func loadOrCreate(at url: URL) throws -> String {
        let fm = FileManager.default
        if let existing = try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           existing.count == 64, existing.allSatisfy({ $0.isHexDigit }) {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return existing
        }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw IngestError.io("cannot generate token")
        }
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        // Create with 0600 from the start so the token is never world-readable, even briefly.
        let fd = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard fd >= 0 else { throw IngestError.io("cannot write token file") }
        defer { close(fd) }
        let data = Array(token.utf8)
        guard write(fd, data, data.count) == data.count else { throw IngestError.io("cannot write token file") }
        return token
    }
}

/// Compares in time independent of where the strings differ (length still leaks, which is fine for a fixed-size token).
public func constantTimeEquals(_ a: String, _ b: String) -> Bool {
    let x = Array(a.utf8), y = Array(b.utf8)
    var diff = x.count ^ y.count
    for i in 0..<max(x.count, y.count) {
        diff |= Int(i < x.count ? x[i] : 0) ^ Int(i < y.count ? y[i] : 0)
    }
    return diff == 0
}

public func parseCookie(_ header: String?, name: String) -> String? {
    guard let header else { return nil }
    for part in header.split(separator: ";") {
        let kv = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if kv.count == 2, kv[0] == name { return kv[1] }
    }
    return nil
}

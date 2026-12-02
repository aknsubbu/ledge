import Foundation

/// Dynamic `Host` header allow-list that tracks live LAN addresses and configured hostnames.
public struct HostAllowList: Sendable {
    public let port: Int
    private let addresses: @Sendable () -> [String]
    private let hostnames: @Sendable () -> [String]

    public init(
        port: Int,
        addresses: @escaping @Sendable () -> [String],
        hostnames: @escaping @Sendable () -> [String]
    ) {
        self.port = port
        self.addresses = addresses
        self.hostnames = hostnames
    }

    public func allows(_ hostHeader: String) -> Bool {
        let candidate = hostHeader.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !candidate.isEmpty else { return false }

        for addr in addresses() {
            let trimmed = addr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmed.isEmpty else { continue }
            let expected = trimmed.contains(":") ? "[\(trimmed)]:\(port)" : "\(trimmed):\(port)"
            if candidate == expected { return true }
        }

        for name in hostnames() {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains(" ") else { continue }
            let expected = trimmed.contains(":") ? "[\(trimmed)]:\(port)" : "\(trimmed):\(port)"
            if candidate == expected { return true }
        }

        return false
    }
}

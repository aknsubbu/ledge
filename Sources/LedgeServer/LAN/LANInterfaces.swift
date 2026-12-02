import Foundation
import Darwin

public struct LANInterface: Equatable, Sendable {
    public enum Family: String, Sendable {
        case ipv4
        case ipv6
    }

    public let name: String
    public let address: String
    public let family: Family

    public init(name: String, address: String, family: Family) {
        self.name = name
        self.address = address
        self.family = family
    }
}

public protocol InterfaceEnumerating: Sendable {
    func current() -> [LANInterface]
}

/// Enumerates active non-loopback network interfaces via `getifaddrs`.
public struct SystemInterfaces: InterfaceEnumerating {
    public init() {}

    public func current() -> [LANInterface] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(first) }

        var result: [LANInterface] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            let flags = ifa.pointee.ifa_flags
            guard (flags & UInt32(IFF_UP)) != 0,
                  (flags & UInt32(IFF_LOOPBACK)) == 0,
                  let addr = ifa.pointee.ifa_addr else { continue }

            let family = Int32(addr.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }

            let name = String(cString: ifa.pointee.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let len: socklen_t = family == AF_INET
                ? socklen_t(MemoryLayout<sockaddr_in>.size)
                : socklen_t(MemoryLayout<sockaddr_in6>.size)
            guard getnameinfo(addr, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            result.append(LANInterface(name: name, address: ip, family: family == AF_INET ? .ipv4 : .ipv6))
        }
        return result
    }
}

public struct InterfaceSelector {
    /// Filters to private-range addresses on non-excluded interfaces (`lo*`, `awdl*`, `llw*` dropped; `utun*` kept).
    public static func eligible(_ all: [LANInterface]) -> [LANInterface] {
        all.filter { iface in
            !isExcludedName(iface.name) && isPrivate(iface.address)
        }
    }

    private static func isExcludedName(_ name: String) -> Bool {
        name.hasPrefix("lo") || name.hasPrefix("awdl") || name.hasPrefix("llw")
    }

    /// Accepts RFC1918 (`10/8`, `172.16/12`, `192.168/16`), IPv4 link-local (`169.254/16`),
    /// Tailscale CGNAT (`100.64/10`), and IPv6 ULA (`fc00::/7`). Rejects `0.0.0.0`, `::`, `127/8`,
    /// `::1`, `fe80::/10`, and all global addresses.
    public static func isPrivate(_ address: String) -> Bool {
        guard !address.contains("%") else { return false }

        var addr4 = in_addr()
        if inet_pton(AF_INET, address, &addr4) == 1 {
            let ip = UInt32(bigEndian: addr4.s_addr)
            if (ip & 0xFF00_0000) == 0x0A00_0000 { return true }   // 10.0.0.0/8
            if (ip & 0xFFF0_0000) == 0xAC10_0000 { return true }   // 172.16.0.0/12
            if (ip & 0xFFFF_0000) == 0xC0A8_0000 { return true }   // 192.168.0.0/16
            if (ip & 0xFFFF_0000) == 0xA9FE_0000 { return true }   // 169.254.0.0/16
            if (ip & 0xFFC0_0000) == 0x6440_0000 { return true }   // 100.64.0.0/10
            return false
        }

        var addr6 = in6_addr()
        if inet_pton(AF_INET6, address, &addr6) == 1 {
            let firstByte = addr6.__u6_addr.__u6_addr8.0
            return (firstByte & 0xFE) == 0xFC                      // fc00::/7
        }

        return false
    }
}

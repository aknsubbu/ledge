import Foundation

/// P4 decision flags for LAN pairing and credential transport (W5 P4 rules (a) & (c)).
public struct LANPolicy: Sendable, Equatable {
    public enum PairingHost: Sendable, Equatable {
        case hostnameThenIP
        case ip
    }

    public var pairingHost: PairingHost
    public var acceptBearerDeviceToken: Bool

    public init(pairingHost: PairingHost = .hostnameThenIP, acceptBearerDeviceToken: Bool = false) {
        self.pairingHost = pairingHost
        self.acceptBearerDeviceToken = acceptBearerDeviceToken
    }

    public static let current = LANPolicy()
}

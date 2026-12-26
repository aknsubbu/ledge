import Foundation
import LedgeProto
import LedgeCore

public struct PairingOffer: Equatable, Sendable {
    public let code: String
    public let expiresAt: Date
    public let scope: DeviceScope

    public init(code: String, expiresAt: Date, scope: DeviceScope) {
        self.code = code
        self.expiresAt = expiresAt
        self.scope = scope
    }
}

public enum PairingError: Error, Equatable {
    case invalid
    case lockedOut(retryAfter: Int)
}

/// Manages single-use, 5-minute 6-digit pairing offers and per-IP brute-force lockouts.
public actor PairingManager {
    private let clock: LedgeClock
    private let devices: DeviceStore
    private var rng: any RandomNumberGenerator & Sendable
    private let failureFloor: Duration

    /// Wrong guesses one code survives, from all addresses together; the per-IP lockout alone lets a peer rotate.
    private static let maxOfferFailures = 10

    private var currentOffer: PairingOffer?
    private var offerFailures = 0
    private var wrongAttempts: [String: Int] = [:]
    private var lockouts: [String: Date] = [:]

    public init(
        clock: LedgeClock,
        devices: DeviceStore,
        rng: any RandomNumberGenerator & Sendable = SystemRandomNumberGenerator(),
        failureFloor: Duration = .milliseconds(150)
    ) {
        self.clock = clock
        self.devices = devices
        self.rng = rng
        self.failureFloor = failureFloor
    }

    public var active: PairingOffer? {
        guard let offer = currentOffer else { return nil }
        guard clock.now() <= offer.expiresAt else {
            currentOffer = nil
            return nil
        }
        return offer
    }

    public func start(scope: DeviceScope) -> PairingOffer {
        let limit = UInt64.max - (UInt64.max % 1_000_000)
        var raw: UInt64
        repeat {
            raw = rng.next()
        } while raw >= limit
        let n = Int(raw % 1_000_000)
        let code = String(format: "%06d", n)
        let offer = PairingOffer(code: code, expiresAt: clock.now().addingTimeInterval(300), scope: scope)
        currentOffer = offer
        offerFailures = 0
        return offer
    }

    public func cancel() {
        currentOffer = nil
    }

    public func redeem(code: String, ip: String, deviceName: String, overHTTPS: Bool = false) async throws -> (device: Device, token: String) {
        let now = clock.now()
        if let lockUntil = lockouts[ip] {
            if now < lockUntil {
                let remaining = max(1, Int(ceil(lockUntil.timeIntervalSince(now))))
                throw PairingError.lockedOut(retryAfter: remaining)
            }
            lockouts.removeValue(forKey: ip)
            wrongAttempts.removeValue(forKey: ip)
        }

        if let offer = currentOffer, now <= offer.expiresAt, constantTimeEquals(code, offer.code) {
            currentOffer = nil
            wrongAttempts[ip] = 0
            return try devices.add(name: deviceName, scope: offer.scope, overHTTPS: overHTTPS)
        }

        if currentOffer != nil {
            offerFailures += 1
            if offerFailures >= Self.maxOfferFailures { currentOffer = nil }
        }

        let attempts = (wrongAttempts[ip] ?? 0) + 1
        let triggeredLockout = attempts >= 5
        if triggeredLockout {
            currentOffer = nil
            wrongAttempts[ip] = 0
        } else {
            wrongAttempts[ip] = attempts
        }

        if failureFloor > .zero {
            try? await clock.sleep(for: failureFloor)
        }
        if triggeredLockout {
            lockouts[ip] = clock.now().addingTimeInterval(600)
        }
        throw PairingError.invalid
    }
}

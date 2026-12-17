import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeServer

@Suite struct LANPairingTests {
    private struct FixedRNG: RandomNumberGenerator, Sendable {
        var value: UInt64
        mutating func next() -> UInt64 { value }
    }

    private func makeStore(clock: LedgeClock) throws -> (store: DeviceStore, file: URL) {
        let dir = try makeTempDir("pair")
        let file = dir.appendingPathComponent("devices.json")
        let store = DeviceStore(file: file, clock: clock, onRevoke: { _ in })
        return (store, file)
    }

    @Test func testCodeIsSixDigitsZeroPadded() async throws {
        let clock = ManualClock()
        let (store, _) = try makeStore(clock: clock)
        let manager = PairingManager(clock: clock, devices: store, rng: FixedRNG(value: 42), failureFloor: .zero)
        let offer = await manager.start(scope: .control)
        #expect(offer.code == "000042")
        #expect(offer.scope == .control)
    }

    @Test func testExpiresAfterFiveMinutes() async throws {
        let clock = ManualClock()
        let (store, _) = try makeStore(clock: clock)
        let manager = PairingManager(clock: clock, devices: store, rng: FixedRNG(value: 123456), failureFloor: .zero)

        _ = await manager.start(scope: .view)
        clock.advance(by: .seconds(299))
        let paired = try await manager.redeem(code: "123456", ip: "192.168.1.10", deviceName: "iPad")
        #expect(paired.device.scope == .view)

        _ = await manager.start(scope: .control)
        clock.advance(by: .seconds(301))
        await #expect(throws: PairingError.invalid) {
            _ = try await manager.redeem(code: "123456", ip: "192.168.1.10", deviceName: "iPad")
        }
    }

    @Test func testSingleUse() async throws {
        let clock = ManualClock()
        let (store, _) = try makeStore(clock: clock)
        let manager = PairingManager(clock: clock, devices: store, rng: FixedRNG(value: 555666), failureFloor: .zero)
        _ = await manager.start(scope: .control)
        let first = try await manager.redeem(code: "555666", ip: "192.168.1.11", deviceName: "iPad A")
        #expect(first.device.name == "iPad A")

        await #expect(throws: PairingError.invalid) {
            _ = try await manager.redeem(code: "555666", ip: "192.168.1.11", deviceName: "iPad B")
        }
    }

    @Test func testFiveWrongAttemptsLockIPTenMinutesAndInvalidateCode() async throws {
        let clock = ManualClock()
        let (store, _) = try makeStore(clock: clock)
        let manager = PairingManager(clock: clock, devices: store, rng: FixedRNG(value: 111222), failureFloor: .zero)
        let offer = await manager.start(scope: .control)

        for _ in 0..<5 {
            await #expect(throws: PairingError.invalid) {
                _ = try await manager.redeem(code: "000000", ip: "192.168.1.50", deviceName: "Bad")
            }
        }

        // 6th with the correct code is locked out for 600s and the offer was invalidated.
        await #expect(throws: PairingError.lockedOut(retryAfter: 600)) {
            _ = try await manager.redeem(code: offer.code, ip: "192.168.1.50", deviceName: "iPad")
        }

        // Still locked at +599 s.
        clock.advance(by: .seconds(599))
        await #expect(throws: PairingError.lockedOut(retryAfter: 1)) {
            _ = try await manager.redeem(code: offer.code, ip: "192.168.1.50", deviceName: "iPad")
        }

        // Another IP is unaffected (needs a new offer because 5th wrong attempt invalidated the old one).
        let offer2 = await manager.start(scope: .control)
        let other = try await manager.redeem(code: offer2.code, ip: "192.168.1.51", deviceName: "Other")
        #expect(other.device.name == "Other")

        // New offer works at +601 s for previously locked IP.
        clock.advance(by: .seconds(2))
        let offer3 = await manager.start(scope: .view)
        let recovered = try await manager.redeem(code: offer3.code, ip: "192.168.1.50", deviceName: "Recovered")
        #expect(recovered.device.name == "Recovered")
    }

    @Test func testStartReplacesPreviousOffer() async throws {
        struct SeqRNG: RandomNumberGenerator, Sendable {
            var values: [UInt64] = [111111, 222222]
            mutating func next() -> UInt64 { values.isEmpty ? 333333 : values.removeFirst() }
        }
        let clock = ManualClock()
        let (store, _) = try makeStore(clock: clock)
        let manager = PairingManager(clock: clock, devices: store, rng: SeqRNG(), failureFloor: .zero)
        let first = await manager.start(scope: .view)
        let second = await manager.start(scope: .control)
        #expect(first.code != second.code)
        await #expect(throws: PairingError.invalid) {
            _ = try await manager.redeem(code: first.code, ip: "192.168.1.10", deviceName: "iPad")
        }
        let res = try await manager.redeem(code: second.code, ip: "192.168.1.10", deviceName: "iPad")
        #expect(res.device.scope == .control)
    }

    @Test func testCancelInvalidatesCode() async throws {
        let clock = ManualClock()
        let (store, _) = try makeStore(clock: clock)
        let manager = PairingManager(clock: clock, devices: store, rng: FixedRNG(value: 777888), failureFloor: .zero)
        let offer = await manager.start(scope: .control)
        await manager.cancel()
        #expect(await manager.active == nil)
        await #expect(throws: PairingError.invalid) {
            _ = try await manager.redeem(code: offer.code, ip: "192.168.1.10", deviceName: "iPad")
        }
    }

    @Test func testWrongCodeIndistinguishable() async throws {
        let clock = ManualClock()
        let (store, _) = try makeStore(clock: clock)
        let floor = Duration.milliseconds(150)
        let manager = PairingManager(clock: clock, devices: store, rng: FixedRNG(value: 654321), failureFloor: floor)

        func assertBlockedUntilFloor(_ block: @escaping @Sendable () async throws -> Void) async throws {
            let task = Task { () -> Error? in
                do {
                    try await block()
                    return nil
                } catch {
                    return error
                }
            }
            #expect(await eventually { clock.sleeperCount >= 1 })
            clock.advance(by: .milliseconds(100))
            // Still sleeping before 150ms.
            try await Task.sleep(for: .milliseconds(10))
            #expect(clock.sleeperCount == 1)
            clock.advance(by: .milliseconds(50))
            let err = await task.value
            #expect(err as? PairingError == .invalid)
        }

        // 1. No active offer
        try await assertBlockedUntilFloor {
            _ = try await manager.redeem(code: "654321", ip: "10.0.0.2", deviceName: "A")
        }

        // 2. Wrong code
        _ = await manager.start(scope: .control)
        try await assertBlockedUntilFloor {
            _ = try await manager.redeem(code: "000000", ip: "10.0.0.3", deviceName: "B")
        }

        // 3. Expired code
        clock.advance(by: .seconds(301))
        try await assertBlockedUntilFloor {
            _ = try await manager.redeem(code: "654321", ip: "10.0.0.4", deviceName: "C")
        }

        // 4. Already-used code
        let offer = await manager.start(scope: .control)
        _ = try await manager.redeem(code: offer.code, ip: "10.0.0.5", deviceName: "D")
        try await assertBlockedUntilFloor {
            _ = try await manager.redeem(code: offer.code, ip: "10.0.0.6", deviceName: "E")
        }
    }

    @Test func testRedeemStoresOnlyHash() async throws {
        let clock = ManualClock()
        let (store, file) = try makeStore(clock: clock)
        let manager = PairingManager(clock: clock, devices: store, rng: FixedRNG(value: 999111), failureFloor: .zero)
        let offer = await manager.start(scope: .control)
        let (_, token) = try await manager.redeem(code: offer.code, ip: "192.168.1.12", deviceName: "iPad Pro")
        let raw = try String(contentsOf: file, encoding: .utf8)
        #expect(!raw.contains(token))
        #expect(raw.contains("iPad Pro"))
    }

    @Test func wrongGuessesFromManyAddressesCancelTheOffer() async throws {
        let clock = ManualClock()
        let (store, _) = try makeStore(clock: clock)
        let manager = PairingManager(clock: clock, devices: store, rng: FixedRNG(value: 123456), failureFloor: .zero)
        _ = await manager.start(scope: .control)
        for i in 1...10 {
            await #expect(throws: PairingError.invalid) {
                _ = try await manager.redeem(code: "000000", ip: "192.168.1.\(i)", deviceName: "x")
            }
        }
        #expect(await manager.active == nil)
        _ = await manager.start(scope: .control)
        await #expect(throws: PairingError.invalid) {
            _ = try await manager.redeem(code: "000000", ip: "192.168.1.50", deviceName: "x")
        }
        #expect(await manager.active != nil, "a new code starts with a fresh count")
    }
}

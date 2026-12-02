import Foundation
import Testing
@testable import LedgeServer

@Suite struct LANInterfaceSelectorTests {
    @Test func testAcceptedTable() {
        let accepted = [
            "10.0.0.1", "10.255.255.254",
            "172.16.0.1", "172.31.255.254",
            "192.168.1.20",
            "169.254.1.1",
            "100.64.0.1", "100.127.255.254",
            "fd12:3456::1", "fc00::1"
        ]
        for addr in accepted {
            #expect(InterfaceSelector.isPrivate(addr), "expected \(addr) to be private")
        }
    }

    @Test func testRejectedTable() {
        let rejected = [
            "0.0.0.0", "8.8.8.8", "169.253.1.1",
            "100.128.0.1", "100.63.255.255",
            "172.32.0.1", "172.15.255.255",
            "127.0.0.1", "::", "::1", "fe80::1",
            "2001:4860:4860::8888"
        ]
        for addr in rejected {
            #expect(!InterfaceSelector.isPrivate(addr), "expected \(addr) to be rejected")
        }
    }

    @Test func testInterfaceNamesFiltered() {
        let input = [
            LANInterface(name: "lo0", address: "10.0.0.1", family: .ipv4),
            LANInterface(name: "awdl0", address: "169.254.10.20", family: .ipv4),
            LANInterface(name: "llw0", address: "fd00::1", family: .ipv6),
            LANInterface(name: "utun3", address: "100.100.1.2", family: .ipv4),
            LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4),
            LANInterface(name: "en1", address: "8.8.8.8", family: .ipv4)
        ]
        let out = InterfaceSelector.eligible(input)
        #expect(out == [
            LANInterface(name: "utun3", address: "100.100.1.2", family: .ipv4),
            LANInterface(name: "en0", address: "192.168.1.20", family: .ipv4)
        ])
    }

    @Test func testPropertyMatchesOracle() {
        struct SeededRNG: RandomNumberGenerator {
            var state: UInt64
            mutating func next() -> UInt64 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return state
            }
        }

        func oracleIPv4(_ b0: UInt8, _ b1: UInt8) -> Bool {
            if b0 == 10 { return true }
            if b0 == 172 && (16...31).contains(b1) { return true }
            if b0 == 192 && b1 == 168 { return true }
            if b0 == 169 && b1 == 254 { return true }
            if b0 == 100 && (64...127).contains(b1) { return true }
            return false
        }

        func oracleIPv6(_ w0: UInt16) -> Bool {
            (w0 & 0xFE00) == 0xFC00
        }

        var rng = SeededRNG(state: 0x5EED_CAFE_BABE)
        let names = ["en0", "en1", "utun3", "lo0", "awdl0", "llw0", "bridge0"]
        var generated: [LANInterface] = []
        var expected: [LANInterface] = []

        for i in 0..<10_000 {
            let b0 = UInt8.random(in: 0...255, using: &rng)
            let b1 = UInt8.random(in: 0...255, using: &rng)
            let b2 = UInt8.random(in: 0...255, using: &rng)
            let b3 = UInt8.random(in: 0...255, using: &rng)
            let addr = "\(b0).\(b1).\(b2).\(b3)"
            let name = names[i % names.count]
            let iface = LANInterface(name: name, address: addr, family: .ipv4)
            generated.append(iface)
            let excluded = name.hasPrefix("lo") || name.hasPrefix("awdl") || name.hasPrefix("llw")
            if !excluded && oracleIPv4(b0, b1) {
                expected.append(iface)
            }
        }

        for i in 0..<2_000 {
            let w0 = UInt16.random(in: 0...UInt16.max, using: &rng)
            let w1 = UInt16.random(in: 0...UInt16.max, using: &rng)
            let w2 = UInt16.random(in: 0...UInt16.max, using: &rng)
            let w7 = UInt16.random(in: 0...UInt16.max, using: &rng)
            let addr = String(format: "%x:%x:%x::%x", w0, w1, w2, w7)
            let name = names[i % names.count]
            let iface = LANInterface(name: name, address: addr, family: .ipv6)
            generated.append(iface)
            let excluded = name.hasPrefix("lo") || name.hasPrefix("awdl") || name.hasPrefix("llw")
            if !excluded && oracleIPv6(w0) {
                expected.append(iface)
            }
        }

        #expect(InterfaceSelector.eligible(generated) == expected)
    }
}

import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeServer

@Suite struct LANDeviceStoreTests {
    @Test func testFileMode0600AndHashOnly() throws {
        let dir = try makeTempDir("devstore")
        let file = dir.appendingPathComponent("devices.json")
        let clock = ManualClock()
        let store = DeviceStore(file: file, clock: clock, onRevoke: { _ in })

        let (device, token) = try store.add(name: "iPad Pro", scope: .control)
        #expect(token.count == 64)
        #expect(device.name == "iPad Pro")

        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        let mode = attrs[.posixPermissions] as? Int
        #expect(mode == 0o600)

        let raw = try String(contentsOf: file, encoding: .utf8)
        #expect(!raw.contains(token))
        let json = try #require(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
        #expect(json.count == 1)
        let hash = try #require(json[0]["tokenHash"] as? String)
        #expect(hash.count == 64)
        #expect(hash.allSatisfy { $0.isHexDigit })
    }

    @Test func testLookupConstantTimeScansAll() throws {
        let dir = try makeTempDir("devstore-ct")
        let file = dir.appendingPathComponent("devices.json")
        let clock = ManualClock()
        final class Counter: @unchecked Sendable {
            let lock = NSLock()
            var count = 0
            func inc() { lock.withLock { count += 1 } }
            func reset() -> Int { lock.withLock { defer { count = 0 }; return count } }
        }
        let counter = Counter()
        let store = DeviceStore(file: file, clock: clock, onRevoke: { _ in }, equals: { a, b in
            counter.inc()
            return constantTimeEquals(a, b)
        })

        let (d1, t1) = try store.add(name: "First", scope: .control)
        let (_, t2) = try store.add(name: "Second", scope: .view)
        let (_, t3) = try store.add(name: "Third", scope: .control)

        // Hit on first entry still scans all 3.
        let found1 = store.lookup(token: t1)
        #expect(found1?.id == d1.id)
        #expect(counter.reset() == 3)

        // Hit on middle/last entry scans all 3.
        #expect(store.lookup(token: t2) != nil)
        #expect(counter.reset() == 3)
        #expect(store.lookup(token: t3) != nil)
        #expect(counter.reset() == 3)

        // Miss scans all 3.
        #expect(store.lookup(token: "wrong-token") == nil)
        #expect(counter.reset() == 3)
    }

    @Test func testRevokeInvokesCallbackAndLookupFails() throws {
        let dir = try makeTempDir("devstore-rev")
        let file = dir.appendingPathComponent("devices.json")
        let clock = ManualClock()
        final class Box: @unchecked Sendable {
            let lock = NSLock(); var revoked: [String] = []
            func add(_ id: String) { lock.withLock { revoked.append(id) } }
            var values: [String] { lock.withLock { revoked } }
        }
        let box = Box()
        let store = DeviceStore(file: file, clock: clock, onRevoke: { box.add($0) })
        let (d, token) = try store.add(name: "iPad", scope: .control)

        try store.revoke(id: d.id)
        #expect(box.values == [d.id])
        #expect(store.lookup(token: token) == nil)
        #expect(store.all.isEmpty)
    }

    @Test func testTouchThrottledToOncePerMinute() throws {
        let dir = try makeTempDir("devstore-touch")
        let file = dir.appendingPathComponent("devices.json")
        let clock = ManualClock()
        final class WriteCount: @unchecked Sendable {
            let lock = NSLock(); var n = 0
            func inc() { lock.withLock { n += 1 } }
            var value: Int { lock.withLock { n } }
        }
        let writes = WriteCount()
        let store = DeviceStore(file: file, clock: clock, onRevoke: { _ in }, onWrite: { writes.inc() })
        let (d, _) = try store.add(name: "iPad", scope: .control)
        let baseWrites = writes.value

        let t0 = Int(clock.now().timeIntervalSince1970)
        store.touch(id: d.id, ip: "192.168.1.10")
        #expect(writes.value == baseWrites + 1)
        #expect(store.all.first?.lastSeenAt == t0)

        clock.advance(by: .seconds(30))
        store.touch(id: d.id, ip: "192.168.1.10")
        clock.advance(by: .seconds(29))
        store.touch(id: d.id, ip: "192.168.1.10")
        #expect(writes.value == baseWrites + 1)
        #expect(store.all.first?.lastSeenAt == t0)

        clock.advance(by: .seconds(2)) // total +61s
        let t1 = Int(clock.now().timeIntervalSince1970)
        store.touch(id: d.id, ip: "192.168.1.11")
        #expect(writes.value == baseWrites + 2)
        #expect(store.all.first?.lastSeenAt == t1)
        #expect(store.all.first?.lastIp == "192.168.1.11")
    }

    @Test func testCorruptFileBackedUpAndEmpty() throws {
        let dir = try makeTempDir("devstore-corrupt")
        let file = dir.appendingPathComponent("devices.json")
        try Data("not-valid-json{{{".utf8).write(to: file)

        let store = DeviceStore(file: file, clock: ManualClock(), onRevoke: { _ in })
        #expect(store.all.isEmpty)

        let entries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(entries.contains(where: { $0.hasPrefix("devices.json.corrupt-") }))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func testRenameTrimsAndRejectsEmpty() throws {
        let dir = try makeTempDir("devstore-rename")
        let file = dir.appendingPathComponent("devices.json")
        let store = DeviceStore(file: file, clock: ManualClock(), onRevoke: { _ in })
        let (d, _) = try store.add(name: "iPad", scope: .control)

        try store.rename(id: d.id, name: "  Studio iPad \n ")
        #expect(store.all.first?.name == "Studio iPad")

        #expect(throws: LedgeError(code: .badRequest, message: "device name cannot be empty")) {
            try store.rename(id: d.id, name: "   \t\n ")
        }
        #expect(store.all.first?.name == "Studio iPad")
    }

    /// Devices paired before the transport was recorded must survive the update, and count as plain HTTP.
    @Test func testADeviceFromAnOlderFileStillLoadsAndCountsAsPlainHTTP() throws {
        let file = try makeTempDir("devices-old").appendingPathComponent("devices.json")
        let token = "old-token"
        try Data(#"[{"id":"dev-1","name":"iPad","scope":"control","pairedAt":1,"tokenHash":"\#(DeviceStore.sha256Hex(token))"}]"#.utf8).write(to: file)

        let store = DeviceStore(file: file)

        #expect(store.lookup(token: token)?.id == "dev-1")
        #expect(store.lookup(token: token, overHTTPS: true) == nil)
    }
}

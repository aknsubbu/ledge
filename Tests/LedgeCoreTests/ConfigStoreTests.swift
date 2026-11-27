import Foundation
import Testing
@testable import LedgeCore

@Suite struct ConfigStoreTests {
    struct Cfg: Codable, Equatable { var n: Int }

    @Test func testRoundTripAndDefault() throws {
        let store = ConfigStore(directory: try makeTempDir())
        #expect(store.read("a.json", default: Cfg(n: 7)) == Cfg(n: 7))
        try store.write(Cfg(n: 1), to: "a.json")
        #expect(store.read("a.json", default: Cfg(n: 7)) == Cfg(n: 1))
    }

    @Test func testAtomicWriteSurvivesCrashSimulation() throws {
        let dir = try makeTempDir()
        let store = ConfigStore(directory: dir)
        try store.write(Cfg(n: 1), to: "a.json")

        struct Crash: Error {}
        let crashing = ConfigStore(directory: dir, beforeRename: { throw Crash() })
        #expect(throws: Crash.self) { try crashing.write(Cfg(n: 2), to: "a.json") }

        // Old content intact, no half-written target.
        #expect(store.read("a.json", default: Cfg(n: 0)) == Cfg(n: 1))
        let data = try Data(contentsOf: dir.appendingPathComponent("a.json"))
        #expect(try JSONDecoder().decode(Cfg.self, from: data) == Cfg(n: 1))
    }

    @Test func testCorruptFileIsBackedUpAndDefaultReturned() throws {
        let dir = try makeTempDir()
        try Data("{not json".utf8).write(to: dir.appendingPathComponent("a.json"))
        let store = ConfigStore(directory: dir)
        #expect(store.read("a.json", default: Cfg(n: 9)) == Cfg(n: 9))
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names.contains { $0.hasPrefix("a.json.corrupt-") })
        #expect(!names.contains("a.json"))
        #expect(try Data(contentsOf: dir.appendingPathComponent(names.first { $0.hasPrefix("a.json.corrupt-") }!)) == Data("{not json".utf8))
    }
}

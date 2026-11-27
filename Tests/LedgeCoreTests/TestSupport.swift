import Foundation
import LedgeProto
@testable import LedgeCore

/// Short temp dir (Unix socket paths must stay under 104 bytes). Never touches the real Ledge dirs.
func makeTempDir(_ tag: String = "lg") throws -> URL {
    let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    let dir = base.appendingPathComponent("\(tag)-\(UInt32.random(in: 0...0xFFFFFF).description)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func makeTestPaths() throws -> Paths {
    let home = try makeTempDir()
    return Paths(appSupport: home, dotLedge: home.appendingPathComponent("dot"))
}

/// Service double: handles one action name, records calls.
final class FakeService: LedgeService, @unchecked Sendable {
    let name: String
    private let lock = NSLock()
    private var _calls: [(String, Data)] = []
    let handles: Set<String>
    let result: Data
    var throwing: LedgeError?

    init(name: String = "fake", handles: Set<String>, result: Data = Data("{}".utf8), throwing: LedgeError? = nil) {
        self.name = name; self.handles = handles; self.result = result; self.throwing = throwing
    }
    var calls: [(String, Data)] { lock.withLock { _calls } }
    func start(hub: Hub) async {}
    func stop() async {}
    func handle(action: String, params: Data) async throws -> Data? {
        guard handles.contains(action) else { return nil }
        lock.withLock { _calls.append((action, params)) }
        if let throwing { throw throwing }
        return result
    }
}

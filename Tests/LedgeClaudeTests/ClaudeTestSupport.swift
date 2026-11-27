import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeClaude

func makeTempDir(_ tag: String = "c2") throws -> URL {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("\(tag)-\(UInt32.random(in: 0...0xFFFFFF))", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}
func makeTestPaths() throws -> Paths {
    let home = try makeTempDir()
    return Paths(appSupport: home, dotLedge: home.appendingPathComponent("dot"))
}

/// Polls (wall clock, short) until `cond` holds; the code under test is driven by ManualClock, never by sleeping.
func waitUntil(timeout: Double = 3, _ cond: @Sendable () async -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if await cond() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await cond()
}

final class LogSpy: LedgeLogging, @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    var lines: [String] { lock.withLock { _lines } }
    func log(_ level: LogLevel, _ message: String) { lock.withLock { _lines.append(message) } }
}

final class FakeCaps: TerminalCapabilities, @unchecked Sendable {
    let result: Bool
    init(_ r: Bool) { result = r }
    func canInject(terminal: TerminalKind, tty: String?) -> Bool { result && tty != nil }
}

struct FakeGit: GitRootResolving {
    var map: [String: (root: String, branch: String?)] = [:]
    func resolve(cwd: String) -> (root: String, branch: String?)? { map[cwd] }
}

func hookIngest(_ event: String, session: String = "s1", ts: Int, cwd: String = "/p", tool: String? = nil,
                input: JSONValue? = nil, extra: [String: JSONValue] = [:], pid: Int? = 4242,
                tty: String? = "/dev/ttys002", term: String? = "Apple_Terminal", tmux: Bool? = false) -> HookIngest {
    var p: [String: JSONValue] = ["session_id": .string(session), "hook_event_name": .string(event), "cwd": .string(cwd)]
    if let tool { p["tool_name"] = .string(tool) }
    if let input { p["tool_input"] = input }
    for (k, v) in extra { p[k] = v }
    return HookIngest(event: event, payload: .object(p), claudePid: pid, tty: tty, termProgram: term, tmux: tmux, ts: ts)
}
func bash(_ cmd: String) -> JSONValue { .object(["command": .string(cmd)]) }

func claudeSlice(_ hub: Hub) async throws -> ClaudeSlice {
    let env = try #require(await hub.snapshot()["claude"])
    return try JSONDecoder().decode(ClaudeSlice.self, from: JSONEncoder().encode(env.data))
}

import Foundation
import LedgeClaude
import LedgeCore
import LedgeProto
import LedgeServer
import Testing
@testable import LedgeApp

struct ClaudeIngestTests {
    /// Replay the actual installer commands against a private socket, without changing Codex settings.
    @Test func codexHooksPublishLiveSessions() async throws {
        let root = URL(fileURLWithPath: "/tmp/ledge-codex-" + UUID().uuidString, isDirectory: true)
        let env = ["LEDGE_HOME": root.path, "HOME": root.path, "PATH": "/usr/bin:/bin"]
        let paths = Paths.fromEnvironment(env)
        let hub = Hub(paths: paths)
        let ingest = ClaudeIngest(shared: ClaudeShared())
        let service = ClaudeService(shared: ingest.shared)
        await service.start(hub: hub)
        let server = IngestServer(paths: paths, handler: ingest.handler)
        try server.acquire()
        defer { try? FileManager.default.removeItem(at: root) }
        let running = Task { try await server.run() }
        defer { server.shutdown() }
        try await server.waitUntilListening()

        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bin = ProcessInfo.processInfo.environment["LEDGE_SHIM_BIN_DIR"] ?? repo.appendingPathComponent(".build/debug").path
        let plan = try AgentHookPlanner.planned(.codex, config: .object([:]), hook: bin + "/ledge-hook", holdSec: 50)
        let events: [(String, SessionStatus?)] = [
            ("SessionStart", .idle), ("UserPromptSubmit", .working), ("PreToolUse", .working),
            ("PostToolUse", .working), ("Interrupt", .idle), ("UserPromptSubmit", .working),
            ("Stop", .done), ("SessionEnd", nil),
        ]
        for (event, expected) in events {
            let command = try #require(plan.newSettings["hooks"]?[event]?[0]?["hooks"]?[0]?["command"]?.stringValue)
            let payload = ["session_id": "integration", "hook_event_name": event, "cwd": root.path, "tool_name": "Bash"]
            let process = Process(), input = Pipe(), output = Pipe()
            process.environment = env
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", command]
            process.standardInput = input
            process.standardOutput = output
            try process.run()
            try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(payload))
            try input.fileHandleForWriting.close()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
            #expect(output.fileHandleForReading.readDataToEndOfFile().isEmpty)
            // The hook waits only 20 ms for a reply to these events, so it can exit before the app has taken one in.
            let deadline = ContinuousClock.now + .seconds(3)
            var slice: ClaudeSlice
            repeat {
                await ingest.shared.registry.flush()
                let data = try #require(await hub.snapshot()["claude"]?.data)
                slice = try JSONDecoder().decode(ClaudeSlice.self, from: JSONEncoder().encode(data))
                if slice.sessions.first?.status == expected { break }
                try await Task.sleep(for: .milliseconds(5))
            } while ContinuousClock.now < deadline
            #expect(slice.approvals.isEmpty)
            if let expected {
                let card = try #require(slice.sessions.first)
                #expect(slice.sessions.count == 1 && card.id == "codex:integration")
                #expect(card.agent == .codex && !card.canInject && card.status == expected)
            } else {
                #expect(slice.sessions.isEmpty)
            }
        }
        await service.stop()
        server.shutdown()
        try await running.value
    }

    @Test func ingestAndActionShareApprovalRegistry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let hub = Hub(paths: Paths(appSupport: root, dotLedge: root.appendingPathComponent("dot")))
        let ingest = ClaudeIngest(shared: ClaudeShared())
        let service = try #require(Composition.makeServices(adapters: .init(claudeShared: ingest.shared))
            .compactMap { $0 as? ClaudeService }.first)
        let handler = ingest.handler
        await hub.setServices([service])
        await service.start(hub: hub)
        let session: JSONValue = .object(["session_id": .string("fixture"), "cwd": .string(root.path)])
        let timestamp = Int(Date().timeIntervalSince1970 * 1_000_000_000)
        let start = await handler.hook(HookIngest(event: "SessionStart", payload: session, ts: timestamp))
        #expect(start.decision == .none)
        let permission: JSONValue = .object([
            "session_id": .string("fixture"), "cwd": .string(root.path),
            "prompt_id": .string("fixture-prompt"), "tool_name": .string("Bash"),
            "tool_input": .object(["command": .string("printf fixture")]),
        ])
        let held = Task {
            await handler.hook(HookIngest(event: "PermissionRequest", payload: permission, ts: timestamp + 1))
        }
        defer { held.cancel() }
        for _ in 0..<100 {
            let data = await hub.snapshot()["claude"]?.data
            if let data {
                let slice = try JSONDecoder().decode(ClaudeSlice.self, from: JSONEncoder().encode(data))
                if let approval = slice.approvals.first(where: { $0.state == .pending }) {
                    #expect(slice.sessions.first?.status == .needsYou)
                    let params = try JSONEncoder().encode(ClaudeDecideParams(approvalId: approval.id, decision: .allow))
                    _ = try await hub.perform(action: "claude.decide", params: params)
                    #expect(await held.value.decision == .allow)
                    await service.stop()
                    return
                }
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Approval from ingest never reached the registered service")
    }

    @Test func statuslineIngestReachesRegisteredUsageService() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let hub = Hub(paths: Paths(appSupport: root, dotLedge: root.appendingPathComponent("dot")))
        let ingest = ClaudeIngest(shared: ClaudeShared())
        setenv("LEDGE_USAGE_POLL", "0", 1)      // the composed service would otherwise read the real Keychain and call the network
        let usage = try #require(Composition.makeServices(adapters: .init(claudeShared: ingest.shared))
            .compactMap { $0 as? UsageService }.first)
        await usage.start(hub: hub)
        let reset = Int(Date().timeIntervalSince1970) + 3600
        let payload = JSONValue.object([
            "rate_limits": .object([
                "five_hour": .object(["used_percentage": .int(38), "resets_at": .int(reset)]),
            ]),
        ])
        await ingest.handler.statusline(StatuslineIngest(payload: payload, ts: 0))
        let data = await hub.snapshot()["usage"]?.data
        #expect(data?["source"]?.stringValue == "statusline")
        #expect(data?["fiveHour"]?["usedPct"]?.doubleValue == 38)
        await usage.stop()
    }
}

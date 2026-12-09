import Foundation
import LedgeClaude
import LedgeCore
import LedgeProto
import LedgeServer
import Testing
@testable import LedgeApp

struct ClaudeIngestTests {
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

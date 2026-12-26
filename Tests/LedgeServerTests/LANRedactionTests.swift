import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeServer

@Suite struct LANRedactionTests {
    private func makePolicy() throws -> PairedDeviceAuth {
        let dir = try makeTempDir("redact")
        let clock = ManualClock()
        let store = DeviceStore(file: dir.appendingPathComponent("devices.json"), clock: clock, onRevoke: { _ in })
        let allow = HostAllowList(port: 47822, addresses: { ["192.168.1.20"] }, hostnames: { [] })
        return PairedDeviceAuth(devices: store, hosts: allow, clock: clock, tls: false)
    }

    private func encodeValue<T: Encodable>(_ value: T) throws -> JSONValue {
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    @Test func testLanSliceForLANClientEqualsEnabledTrue() throws {
        let policy = try makePolicy()
        let full = LanSlice(
            enabled: true,
            port: 47822,
            urls: ["http://mac.local:47822"],
            tls: false,
            pairing: LanPairing(code: "123456", expiresAt: 100, scope: .control, url: "http://mac.local:47822/pair?c=123456", qrAssetId: "pair-123456"),
            devices: [LanDevice(id: "d1", name: "iPad", scope: .control, pairedAt: 10)]
        )
        let env = AnySliceEnvelope(rev: 5, status: .ok, updatedAt: 50, data: try encodeValue(full))
        let out = policy.filter(sliceName: "lan", env, principal: .device(id: "d1", scope: .control))
        #expect(out.data == .object(["enabled": .bool(true)]))
    }

    @Test func testSettingsLosesPinnedServerSecrets() throws {
        let policy = try makePolicy()
        var settings = SettingsSlice.defaults
        settings.pinnedServers = [
            PinnedServer(key: "api", label: "API", port: 3000, cwd: "/Users/me/api", startCommand: "npm start --secret=xyz", logPath: "/tmp/api.log")
        ]
        let env = AnySliceEnvelope(rev: 1, status: .ok, updatedAt: 10, data: try encodeValue(settings))
        let out = policy.filter(sliceName: "settings", env, principal: .device(id: "d1", scope: .control))
        let servers = try #require(out.data?["pinnedServers"]?.arrayValue)
        #expect(servers.count == 1)
        #expect(servers[0]["key"]?.stringValue == "api")
        #expect(servers[0]["label"]?.stringValue == "API")
        #expect(servers[0]["port"]?.intValue == 3000)
        #expect(servers[0]["startCommand"] == nil)
        #expect(servers[0]["logPath"] == nil)
    }

    @Test func testSettingsLosesScanRootsRepoOpenerLanAndFocusShortcuts() throws {
        let policy = try makePolicy()
        var settings = SettingsSlice.defaults
        settings.scanRoots = ["/Users/me/Secret"]
        settings.repoOpener = ["code", "{path}"]
        settings.focus = SettingsFocus(onShortcut: "Work Focus", offShortcut: "End Focus")
        settings.lan = SettingsLan(port: 47822, hostnames: ["secret.local"], tls: LanTLS(certPath: "/a", keyPath: "/b"), blockedActions: ["proc.terminate"])
        let env = AnySliceEnvelope(rev: 1, status: .ok, updatedAt: 10, data: try encodeValue(settings))
        let out = policy.filter(sliceName: "settings", env, principal: .device(id: "d1", scope: .control))
        #expect(out.data?["scanRoots"] == nil)
        #expect(out.data?["repoOpener"] == nil)
        #expect(out.data?["lan"] == nil)
        #expect(out.data?["focus"]?["onShortcut"] == nil)
        #expect(out.data?["focus"]?["offShortcut"] == nil)
    }

    @Test func testSettingsKeepsUiMode() throws {
        let policy = try makePolicy()
        var settings = SettingsSlice.defaults
        settings.ui = SettingsUI(mode: .both)
        let env = AnySliceEnvelope(rev: 1, status: .ok, updatedAt: 10, data: try encodeValue(settings))
        let out = policy.filter(sliceName: "settings", env, principal: .device(id: "d1", scope: .view))
        #expect(out.data?["ui"]?["mode"]?.stringValue == "both")
    }

    /// Copied text can be a password or a key, and a View-only device cannot use the history anyway.
    @Test func testClipboardHistoryNeedsControl() throws {
        let policy = try makePolicy()
        let history = JSONValue.object(["items": .array([.object(["id": .string("c1"), "preview": .string("hunter2"), "at": .int(10)])])])
        let env = AnySliceEnvelope(rev: 3, status: .ok, updatedAt: 10, data: history)

        let view = policy.filter(sliceName: "clipboard", env, principal: .device(id: "d1", scope: .view))
        #expect(view.data == nil)
        #expect(view.status == .unavailable)
        #expect(view.message == "Hidden on View only devices")
        #expect(view.rev == 3)

        let control = policy.filter(sliceName: "clipboard", env, principal: .device(id: "d2", scope: .control))
        #expect(control.data == history)
        #expect(control.status == .ok)
    }

    @Test func testApprovalCwdBasenameOnly() throws {
        let policy = try makePolicy()
        let claude = ClaudeSlice(
            sessions: [],
            approvals: [
                Approval(
                    id: "ap-1", sessionId: "s1", tool: "Bash", summary: "Run tests",
                    detail: "swift test --filter LAN", cwd: "/Users/me/Dev/ledge",
                    createdAt: 10, deadlineAt: 60, state: .pending
                )
            ]
        )
        let env = AnySliceEnvelope(rev: 2, status: .ok, updatedAt: 20, data: try encodeValue(claude))
        let out = policy.filter(sliceName: "claude", env, principal: .device(id: "d1", scope: .control))
        let approvals = try #require(out.data?["approvals"]?.arrayValue)
        #expect(approvals[0]["cwd"]?.stringValue == "ledge")
        #expect(approvals[0]["detail"]?.stringValue == "swift test --filter LAN")
    }

    @Test func testSessionCwdBasenameOnly() throws {
        let policy = try makePolicy()
        let claude = ClaudeSlice(
            sessions: [
                Session(
                    id: "s1", pid: 100, tty: "/dev/ttys001", terminal: .terminalApp, canInject: true,
                    cwd: "/Users/me/Dev/ledge", project: "ledge", branch: "main",
                    startedAt: 1, lastEventAt: 2, status: .working, activity: "Editing"
                )
            ],
            approvals: []
        )
        let env = AnySliceEnvelope(rev: 2, status: .ok, updatedAt: 20, data: try encodeValue(claude))
        let out = policy.filter(sliceName: "claude", env, principal: .device(id: "d1", scope: .view))
        let sessions = try #require(out.data?["sessions"]?.arrayValue)
        #expect(sessions[0]["cwd"]?.stringValue == "ledge")
    }

    @Test func testOtherSlicesUntouched() throws {
        let policy = try makePolicy()
        let note = AnySliceEnvelope(rev: 1, status: .ok, updatedAt: 10, data: .object(["text": .string("hello")]))
        #expect(policy.filter(sliceName: "note", note, principal: .device(id: "d1", scope: .control)) == note)

        // appinfo sets client: {kind:"lan", scope:"view"}
        let appinfo = AppInfoSlice(version: "1", port: 47821, displayName: "Mac", connectedClients: 1)
        let appEnv = AnySliceEnvelope(rev: 1, status: .ok, updatedAt: 10, data: try encodeValue(appinfo))
        let filteredApp = policy.filter(sliceName: "appinfo", appEnv, principal: .device(id: "d1", scope: .view))
        #expect(filteredApp.data?["client"]?["kind"]?.stringValue == "lan")
        #expect(filteredApp.data?["client"]?["scope"]?.stringValue == "view")
    }

    @Test func testFilterAppliedToSnapshotAndSSE() async throws {
        let dir = try makeTempDir("redact-http")
        let ui = dir.appendingPathComponent("ui")
        try FileManager.default.createDirectory(at: ui, withIntermediateDirectories: true)
        let clock = ManualClock()
        let hub = Hub(paths: try makeTestPaths(), clock: clock)
        let store = DeviceStore(file: dir.appendingPathComponent("devices.json"), clock: clock, onRevoke: { _ in })
        let (_, token) = try store.add(name: "iPad", scope: .view)

        let port = try reserveLoopbackPort()

        let allow = HostAllowList(port: port, addresses: { ["192.168.1.20"] }, hostnames: { [] })
        let policy = PairedDeviceAuth(devices: store, hosts: allow, clock: clock, tls: false)
        let registry = ListenerRegistry(hub: hub, token: nil, uiDir: ui, clock: clock, logger: NullLogger())
        _ = try await registry.add(ListenerSpec(id: "lan-r", bind: .hostname("127.0.0.1", port: port), auth: policy))

        do {
            var settings = SettingsSlice.defaults
            settings.scanRoots = ["/Users/secret/path"]
            await hub.publish("settings", status: .ok, message: nil, data: settings)
            await hub.publish("lan", status: .ok, message: nil, data: LanSlice(enabled: true, port: port, urls: ["http://192.168.1.20:\(port)"], tls: false, devices: []))

            let snap = try await httpRequest(port: port, path: "/api/snapshot", host: "192.168.1.20:\(port)", headers: ["Cookie": "ledge_device=\(token)"])
            #expect(snap.status == 200)
            #expect(!snap.text.contains("/Users/secret/path"))
            #expect(!snap.text.contains("\"urls\""))

            let sse = try openRequest(port: port, path: "/api/events", host: "192.168.1.20:\(port)", headers: ["Cookie": "ledge_device=\(token)"])
            #expect(await eventually { await hub.connectedClients == 1 })
            await hub.publish("settings", status: .ok, message: nil, data: settings)
            let eventText = try #require(await sse.read(until: "\"name\":\"settings\"", timeout: 3))
            #expect(!eventText.contains("/Users/secret/path"))
            withExtendedLifetime(sse) {}
            await registry.removeAll()
        } catch {
            await registry.removeAll()
            throw error
        }
    }
}

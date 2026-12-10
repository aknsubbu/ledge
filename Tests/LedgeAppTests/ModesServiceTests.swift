import Foundation
import LedgeCore
import LedgeProto
import LedgeServer
import Testing
@testable import LedgeApp

@Suite struct ModesServiceTests {
    @Test func runsActionsInOrderAndClearsActiveAfterPartialFailure() async throws {
        let rig = try await Rig(actions: ["first", "failure", "last"])
        defer { rig.removeFiles() }

        let result = try await rig.apply()
        #expect(await rig.actions.calls == ["first", "failure", "last"])
        #expect(result.results.map(\.ok) == [true, false, true])
        #expect(result.results[1].error == ActionErrorBody(code: .denied, message: "fixture refusal"))

        let raw = try #require(await rig.hub.snapshot()["modes"]?.data)
        let persisted = try JSONDecoder().decode(ModesSlice.self, from: JSONEncoder().encode(raw))
        #expect(persisted.active == nil)
        #expect(persisted.presets == rig.preset.presets)
    }

    @Test func timesOutAnUncooperativeActionAndRunsTheNext() async throws {
        let rig = try await Rig(actions: ["slow", "last"], timeout: .milliseconds(30))
        defer { rig.removeFiles() }

        let result = try await rig.apply()
        #expect(await rig.actions.calls == ["slow", "last"])
        #expect(await !rig.actions.finishedSlow)
        #expect(result.results[0].error == ActionErrorBody(code: .unavailable, message: "timed out"))
        #expect(result.results[1].ok)
    }

    @Test func rejectsNestedModeActionsButContinues() async throws {
        let rig = try await Rig(actions: ["mode.apply", "modes.setActive", "last"])
        defer { rig.removeFiles() }
        let result = try await rig.apply()
        #expect(result.results.map { $0.error?.code } == [.badRequest, .badRequest, nil])
        #expect(await rig.actions.calls == ["last"])
    }

    @Test func unknownPresetIsNotFoundAndOtherActionsAreNotClaimed() async throws {
        let rig = try await Rig(actions: [])
        defer { rig.removeFiles() }
        await #expect(throws: LedgeError(code: .notFound, message: "mode preset not found")) {
            _ = try await rig.apply(id: "missing")
        }
        #expect(try await rig.service.handle(action: "other", params: Data()) == nil)
    }

    @Test func compositeActionHonorsTheRequestPolicy() async throws {
        let rig = try await Rig(actions: ["restricted", "last"])
        defer { rig.removeFiles() }
        let listeners = ListenerRegistry(hub: rig.hub, token: nil, uiDir: nil)
        let port = try await listeners.add(
            ListenerSpec(id: "test", bind: .hostname("127.0.0.1", port: 0), auth: ModesTestPolicy())
        )
        let session = URLSession(configuration: .ephemeral)
        do {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/actions/restricted")!)
            request.httpMethod = "POST"
            request.httpBody = Data("{}".utf8)
            let (_, denied) = try await session.data(for: request)
            #expect((denied as? HTTPURLResponse)?.statusCode == 403)

            request.url = URL(string: "http://127.0.0.1:\(port)/api/actions/mode.apply")
            request.httpBody = try JSONEncoder().encode(ModeApplyParams(id: "test"))
            let (bytes, allowed) = try await session.data(for: request)
            #expect((allowed as? HTTPURLResponse)?.statusCode == 200)
            let response = try JSONDecoder().decode(ModeResponse.self, from: bytes)
            #expect(response.data.results.map { $0.error?.code } == [.denied, nil])
            #expect(await rig.actions.calls == ["last"])

            // Direct, in-process application still has permission to run the full preset.
            #expect(try await rig.apply().results.allSatisfy(\.ok))
            #expect(await rig.actions.calls == ["last", "restricted", "last"])
            #expect(await rig.hub.snapshot()["modes"]?.data?["active"]?.stringValue == "test")
        } catch {
            session.invalidateAndCancel()
            await listeners.remove("test")
            throw error
        }
        session.invalidateAndCancel()
        await listeners.remove("test")
    }

    private struct ModeResponse: Decodable { let data: ModeApplyResult }

    private struct ModesTestPolicy: AuthPolicy {
        func authorize(_ req: RequestInfo) -> AuthDecision { .allow(.device(id: "test", scope: .control)) }
        func filter(sliceName: String, _ env: AnySliceEnvelope, principal: Principal) -> AnySliceEnvelope { env }
        func allows(action: String, principal: Principal) -> Bool { action != "restricted" }
    }

    private struct Rig {
        let hub: Hub
        let service: ModesService
        let actions = ActionRecorder()
        let preset: ModesSlice

        init(actions names: [String], timeout: Duration = .seconds(10)) async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-modes-\(UUID())")
            hub = Hub(paths: Paths(appSupport: root, dotLedge: root.appendingPathComponent("dot")))
            service = ModesService(actionTimeout: timeout)
            preset = ModesSlice(active: "test", presets: [
                ModePreset(id: "test", name: "Test", actions: names.map { ModeAction(action: $0, params: .object([:])) })
            ])
            try hub.config.write(preset, to: "modes.json")
            let settings = SettingsService()
            await settings.start(hub: hub)
            await service.start(hub: hub)
            await hub.setServices([settings, service, actions])
        }

        func apply(id: String = "test") async throws -> ModeApplyResult {
            let params = try JSONEncoder().encode(ModeApplyParams(id: id))
            let data = try #require(try await service.handle(action: "mode.apply", params: params))
            return try JSONDecoder().decode(ModeApplyResult.self, from: data)
        }

        func removeFiles() { try? FileManager.default.removeItem(at: hub.paths.appSupport) }
    }

    private actor ActionRecorder: LedgeService {
        nonisolated let name = "fixture"
        var calls: [String] = []
        var finishedSlow = false

        func start(hub: Hub) async {}
        func stop() async {}
        func handle(action: String, params: Data) async throws -> Data? {
            calls.append(action)
            if action == "failure" { throw LedgeError(code: .denied, message: "fixture refusal") }
            if action == "slow" {
                await withCheckedContinuation { continuation in
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2) { continuation.resume() }
                }
                finishedSlow = true
            }
            return Data("{}".utf8)
        }
    }
}

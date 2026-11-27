import Foundation
import Testing
import LedgeProto
@testable import LedgeCore

@Suite struct ActionRouterTests {
    private func router(_ services: [LedgeService]) async throws -> ActionRouter {
        let hub = Hub(paths: try makeTestPaths())
        await hub.setServices(services)
        return ActionRouter(hub: hub)
    }
    private func json(_ d: Data) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: d) as! [String: Any]
    }

    @Test func testSuccessWithResultWrapsData() async throws {
        let r = try await router([FakeService(handles: ["a"], result: Data("{\"path\":\"/x\"}".utf8))])
        let out = await r.respond(action: "a", body: Data("{}".utf8))
        #expect(out.status == 200)
        let j = try json(out.body)
        #expect(j["ok"] as? Bool == true)
        #expect((j["data"] as? [String: Any])?["path"] as? String == "/x")
    }

    @Test func testEmptyObjectResultOmitsData() async throws {
        let r = try await router([FakeService(handles: ["a"])])
        let out = await r.respond(action: "a", body: Data())
        let j = try json(out.body)
        #expect(j["ok"] as? Bool == true)
        #expect(j["data"] == nil)
    }

    @Test func testUnknownActionIsNotFound() async throws {
        let r = try await router([])
        let out = await r.respond(action: "nope", body: Data("{}".utf8))
        let j = try json(out.body)
        #expect(j["ok"] as? Bool == false)
        #expect((j["error"] as? [String: Any])?["code"] as? String == "notFound")
    }

    @Test func testThrownLedgeErrorMapsToItsCode() async throws {
        let r = try await router([FakeService(handles: ["a"], throwing: LedgeError(code: .invalidState, message: "not pending"))])
        let out = await r.respond(action: "a", body: Data("{}".utf8))
        let err = try #require(json(out.body)["error"] as? [String: Any])
        #expect(err["code"] as? String == "invalidState")
        #expect(err["message"] as? String == "not pending")
    }

    @Test func testDeniedIs403AndInvalidJSONIsBadRequest() async throws {
        let r = try await router([FakeService(handles: ["a"], throwing: LedgeError(code: .denied, message: "no"))])
        #expect(await r.respond(action: "a", body: Data("{}".utf8)).status == 403)
        let bad = await r.respond(action: "a", body: Data("{oops".utf8))
        #expect((try json(bad.body)["error"] as? [String: Any])?["code"] as? String == "badRequest")
    }

    @Test func testUnexpectedErrorIsInternalWithoutLeakingDetails() async throws {
        struct Boom: Error, CustomStringConvertible { var description: String { "secret-path-/etc" } }
        final class Thrower: LedgeService, @unchecked Sendable {
            let name = "t"
            func start(hub: Hub) async {}
            func stop() async {}
            func handle(action: String, params: Data) async throws -> Data? { throw Boom() }
        }
        let r = try await router([Thrower()])
        let out = await r.respond(action: "a", body: Data("{}".utf8))
        let err = try #require(json(out.body)["error"] as? [String: Any])
        #expect(err["code"] as? String == "internal")
        #expect(!String(decoding: out.body, as: UTF8.self).contains("secret-path"))
    }
}

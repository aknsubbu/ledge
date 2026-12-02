import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct AppLauncherServiceTests {
    @Test func testIconProviderCachesRenderOnce() async throws {
        let h = try AppLauncherHarness()
        let url = URL(fileURLWithPath: "/Applications/Terminal.app")
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4])
        h.resolver.urls = ["com.apple.Terminal": url]
        h.renderer.dataByURL = [url: png]
        await h.start()

        let a1 = try #require(await h.hub.asset(kind: "icon", id: "com.apple.Terminal"))
        let a2 = try #require(await h.hub.asset(kind: "icon", id: "com.apple.Terminal"))
        #expect(a1.contentType == "image/png")
        #expect(a1.bytes == png)
        #expect(a2.bytes == png)
        #expect(h.renderer.renders.count == 1)
        #expect(h.renderer.renders.first?.pixels == 64)
        await h.service.stop()
    }

    @Test func testIconProviderRejectsInvalidIdAndUnknownBundle() async throws {
        let h = try AppLauncherHarness()
        h.resolver.urls = ["com.apple.Terminal": URL(fileURLWithPath: "/Applications/Terminal.app")]
        await h.start()

        for bad in ["", ".", "..", "../etc", "a/b", "com apple", "id?x=1"] {
            #expect(await h.hub.asset(kind: "icon", id: bad) == nil)
        }
        #expect(h.resolver.calls.isEmpty)

        #expect(await h.hub.asset(kind: "icon", id: "com.example.missing") == nil)
        #expect(h.resolver.calls == ["com.example.missing"])
        #expect(h.renderer.renders.isEmpty)
        await h.service.stop()
    }

    @Test func testIconProviderEvictsOldestBeyondCacheLimit() async throws {
        let h = try AppLauncherHarness()
        for i in 0...64 {
            let id = "com.example.app\(i)"
            let url = URL(fileURLWithPath: "/Applications/App\(i).app")
            h.resolver.urls[id] = url
            h.renderer.dataByURL[url] = Data([0x89, 0x50, 0x4E, 0x47, UInt8(i)])
        }
        await h.start()

        // Fill 0...64 (65 items => cache capacity 64 evicts app0).
        for i in 0...64 {
            #expect(await h.hub.asset(kind: "icon", id: "com.example.app\(i)") != nil)
        }
        #expect(h.renderer.renders.count == 65)

        // Requesting app1 hits cache; requesting app0 re-renders.
        #expect(await h.hub.asset(kind: "icon", id: "com.example.app1") != nil)
        #expect(h.renderer.renders.count == 65)
        #expect(await h.hub.asset(kind: "icon", id: "com.example.app0") != nil)
        #expect(h.renderer.renders.count == 66)
        await h.service.stop()
    }

    @Test func testAppLaunchUnknownBundleIdIsNotFound() async throws {
        let h = try AppLauncherHarness()
        await h.start()
        let err = await macThrownError {
            try await h.call("app.launch", #"{"bundleId":"com.example.unknown"}"#)
        }
        #expect(err?.code == .notFound)
        #expect(h.opener.opened.isEmpty)
        await h.service.stop()
    }

    @Test func testAppLaunchOpensResolvedURL() async throws {
        let h = try AppLauncherHarness()
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        h.resolver.urls = ["com.apple.Terminal": url]
        await h.start()
        let res = try await h.call("app.launch", #"{"bundleId":"com.apple.Terminal"}"#)
        #expect(res != nil)
        #expect(h.opener.opened == [url])
        await h.service.stop()
    }

    @Test func testAppLaunchOpenFailureIsInternal() async throws {
        struct Boom: Error {}
        let h = try AppLauncherHarness()
        h.resolver.urls = ["com.apple.Terminal": URL(fileURLWithPath: "/Applications/Terminal.app")]
        h.opener.error = Boom()
        await h.start()
        let err = await macThrownError {
            try await h.call("app.launch", #"{"bundleId":"com.apple.Terminal"}"#)
        }
        #expect(err?.code == .internal)
        await h.service.stop()
    }

    @Test func testBadParamsAreBadRequestAndOtherActionsAreNotMine() async throws {
        let h = try AppLauncherHarness()
        await h.start()
        let bad = await macThrownError { try await h.call("app.launch", "{}") }
        #expect(bad?.code == .badRequest)
        let empty = await macThrownError { try await h.call("app.launch", #"{"bundleId":""}"#) }
        #expect(empty?.code == .badRequest)
        #expect(try await h.call("windows.snap", "{}") == nil)
        await h.service.stop()
    }
}

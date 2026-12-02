import CoreGraphics
import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct WindowsServiceTests {
    @Test func testStartPublishesLoadingBeforeListing() async throws {
        let h = try WindowsHarness()
        let updates = await h.hub.subscribe()
        await h.start()
        var firstStatus: SliceStatus?
        for await u in updates where u.name == "windows" {
            firstStatus = u.envelope.status
            break
        }
        #expect(firstStatus == .loading)
        await h.service.stop()
    }

    @Test func testListFiltersLayerOffscreenAndSmallWindows() async throws {
        let h = try WindowsHarness()
        h.windows.windowsList = [
            WindowsTestFixtures.window(id: 1, app: "MenuItem", frame: CGRect(x: 100, y: 10, width: 200, height: 200), layer: 25),
            WindowsTestFixtures.window(id: 2, app: "Hidden", frame: CGRect(x: 100, y: 100, width: 200, height: 200), onScreen: false),
            WindowsTestFixtures.window(id: 3, app: "Tiny80", frame: CGRect(x: 100, y: 100, width: 80, height: 80)),
            WindowsTestFixtures.window(id: 4, app: "TinyH", frame: CGRect(x: 100, y: 100, width: 200, height: 80)),
            WindowsTestFixtures.window(id: 5, app: "TinyW", frame: CGRect(x: 100, y: 100, width: 80, height: 200)),
            WindowsTestFixtures.window(id: 6, app: "JustBigEnough", frame: CGRect(x: 100, y: 100, width: 81, height: 81)),
        ]
        h.ax.titles = [6: "Valid"]
        await h.start()
        let slice = try #require(await h.windowsSlice())
        #expect(slice.windows.map(\.id) == [6])
        #expect(slice.windows.first?.title == "Valid")
        await h.service.stop()
    }

    @Test func testExcludesLedgeOwnWindows() async throws {
        let h = try WindowsHarness()
        h.windows.windowsList = [
            WindowsTestFixtures.window(id: 10, pid: h.ledgePid, app: "Ledge", frame: CGRect(x: 0, y: 0, width: 1152, height: 792)),
            WindowsTestFixtures.window(id: 11, pid: 500, app: "Terminal", frame: CGRect(x: 100, y: 100, width: 800, height: 600), frontmost: true),
        ]
        h.ax.titles = [11: "claude"]
        await h.start()
        let slice = try #require(await h.windowsSlice())
        #expect(slice.windows.map(\.id) == [11])
        await h.service.stop()
    }

    @Test func testTitleFallsBackToAppNameWhenAXTitleEmpty() async throws {
        let h = try WindowsHarness()
        h.windows.windowsList = [
            WindowsTestFixtures.window(id: 20, app: "Finder"),
            WindowsTestFixtures.window(id: 21, app: "Safari"),
            WindowsTestFixtures.window(id: 22, app: "Xcode"),
        ]
        h.ax.titles = [20: nil, 21: "", 22: "Ledge.xcodeproj"]
        await h.start()
        let slice = try #require(await h.windowsSlice())
        #expect(slice.windows.map(\.title) == ["Finder", "Safari", "Ledge.xcodeproj"])
        await h.service.stop()
    }

    @Test func testWindowOnOtherDisplayExcluded() async throws {
        let h = try WindowsHarness(screens: [WindowsTestFixtures.mainScreen, WindowsTestFixtures.leftScreen])
        // Ledge window is on main, so default target becomes `left` (largest non-Ledge).
        // `left` axFrame is (-2560, -458, 2560, 1440).
        h.windows.windowsList = [
            WindowsTestFixtures.window(id: 30, pid: h.ledgePid, app: "Ledge", frame: CGRect(x: 100, y: 100, width: 900, height: 600)),
            WindowsTestFixtures.window(id: 31, app: "OnMain", frame: CGRect(x: 200, y: 200, width: 600, height: 400)),
            WindowsTestFixtures.window(id: 32, app: "OnLeft", frame: CGRect(x: -2000, y: -100, width: 800, height: 600)),
        ]
        h.ax.titles = [31: "MainWin", 32: "LeftWin"]
        await h.start()
        let slice = try #require(await h.windowsSlice())
        #expect(slice.screen == WindowsScreen(w: 2560, h: 1440))
        #expect(slice.windows.map(\.id) == [32])
        await h.service.stop()
    }

    @Test func testCoordinatesRelativeToTargetScreen() async throws {
        let h = try WindowsHarness(screens: [WindowsTestFixtures.mainScreen, WindowsTestFixtures.leftScreen])
        h.settings.target = "left"
        // left axFrame origin is (-2560, -458). Window at (-1280, -258, 800, 600) => relative (1280, 200).
        h.windows.windowsList = [
            WindowsTestFixtures.window(id: 40, app: "Code", frame: CGRect(x: -1280, y: -258, width: 800, height: 600), frontmost: true),
        ]
        h.ax.titles = [40: "Workspace"]
        await h.start()
        let slice = try #require(await h.windowsSlice())
        let w = try #require(slice.windows.first)
        #expect(w.x == 1280)
        #expect(w.y == 200)
        #expect(w.w == 800)
        #expect(w.h == 600)
        #expect(w.frontmost == true)
        await h.service.stop()
    }

    @Test func testUntrustedPublishesDeniedWithAccessibilityMessage() async throws {
        let h = try WindowsHarness(trusted: false)
        h.windows.windowsList = [WindowsTestFixtures.window(id: 1)]
        await h.start()
        let env = try #require(await h.slice())
        #expect(env.status == .denied)
        #expect(env.message == "Accessibility access denied — enable Ledge in System Settings › Privacy & Security › Accessibility")
        #expect(env.data == nil)
        #expect(h.windows.listCalls == 0)
        #expect(h.ax.titleCalls == 0)
        await h.service.stop()
    }

    @Test func testPollsOnlyWhileClientsConnected() async throws {
        let h = try WindowsHarness()
        await h.start()
        _ = try #require(await h.windowsSlice())
        #expect(h.windows.listCalls == 1)

        // 0 clients: advancing 10 s keeps listing count at 1.
        for _ in 0..<5 {
            await h.waitForSleepers()
            h.clock.advance(by: .seconds(2))
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(h.windows.listCalls == 1)

        // 1 client: advancing 10 s adds 5 listings.
        h.clients.count = 1
        for i in 1...5 {
            await h.waitForSleepers()
            h.clock.advance(by: .seconds(2))
            let reached = await macDrive(h.clock) { h.windows.listCalls == 1 + i }
            #expect(reached || h.windows.listCalls == 1 + i)
        }
        #expect(h.windows.listCalls == 6)

        // Back to 0 clients: no further listings.
        h.clients.count = 0
        for _ in 0..<5 {
            await h.waitForSleepers()
            h.clock.advance(by: .seconds(2))
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(h.windows.listCalls == 6)
        await h.service.stop()
    }

    @Test func testSnapConvertsFractionsAndCallsAX() async throws {
        let h = try WindowsHarness()
        h.windows.windowsList = [
            WindowsTestFixtures.window(id: 42, app: "Terminal", frame: CGRect(x: 100, y: 100, width: 600, height: 500)),
        ]
        await h.start()
        _ = await h.windowsSlice()
        let res = try await h.call("windows.snap", #"{"id":42,"rect":{"x":0,"y":0,"w":0.5,"h":1}}"#)
        #expect(res != nil)
        #expect(h.ax.setFrames.count == 1)
        #expect(h.ax.setFrames.first?.id == 42)
        #expect(h.ax.setFrames.first?.rect == CGRect(x: 0, y: 32, width: 756, height: 950))
        await h.service.stop()
    }

    @Test func testSnapRejectsFullscreenWindowAsUnsupported() async throws {
        let h = try WindowsHarness()
        h.windows.windowsList = [WindowsTestFixtures.window(id: 50)]
        h.ax.fullscreen = [50: true]
        await h.start()
        _ = await h.windowsSlice()
        let err = await macThrownError {
            try await h.call("windows.snap", #"{"id":50,"rect":{"x":0,"y":0,"w":0.5,"h":1}}"#)
        }
        #expect(err?.code == .unsupported)
        #expect(h.ax.setFrames.isEmpty)
        await h.service.stop()
    }

    @Test func testSnapUnknownIdIsNotFound() async throws {
        let h = try WindowsHarness()
        h.windows.windowsList = [WindowsTestFixtures.window(id: 60)]
        await h.start()
        _ = await h.windowsSlice()
        let err = await macThrownError {
            try await h.call("windows.snap", #"{"id":999,"rect":{"x":0,"y":0,"w":0.5,"h":1}}"#)
        }
        #expect(err?.code == .notFound)
        #expect(h.ax.setFrames.isEmpty)
        await h.service.stop()
    }

    @Test func testSnapStaleIdAfterWindowClosedIsNotFound() async throws {
        let h = try WindowsHarness()
        h.windows.windowsList = [WindowsTestFixtures.window(id: 70)]
        await h.start()
        _ = await h.windowsSlice()
        // Window 70 closes before snap arrives; a different window 71 now exists.
        h.windows.windowsList = [WindowsTestFixtures.window(id: 71)]
        let err = await macThrownError {
            try await h.call("windows.snap", #"{"id":70,"rect":{"x":0,"y":0,"w":0.5,"h":1}}"#)
        }
        #expect(err?.code == .notFound)
        #expect(h.ax.setFrames.isEmpty)
        await h.service.stop()
    }

    @Test func testSnapOutOfRangeFractionsAreBadRequest() async throws {
        let h = try WindowsHarness()
        h.windows.windowsList = [WindowsTestFixtures.window(id: 80)]
        await h.start()
        _ = await h.windowsSlice()
        let invalidRects = [
            #"{"id":80,"rect":{"x":-0.1,"y":0,"w":0.5,"h":1}}"#,
            #"{"id":80,"rect":{"x":0,"y":1.1,"w":0.5,"h":0.5}}"#,
            #"{"id":80,"rect":{"x":0,"y":0,"w":0,"h":1}}"#,
            #"{"id":80,"rect":{"x":0,"y":0,"w":0.5,"h":-0.2}}"#,
            #"{"id":80,"rect":{"x":0.6,"y":0,"w":0.5,"h":1}}"#,
            #"{"id":80,"rect":{"x":0,"y":0.6,"w":1,"h":0.5}}"#,
            #"{"id":"bad"}"#,
        ]
        for json in invalidRects {
            let err = await macThrownError { try await h.call("windows.snap", json) }
            #expect(err?.code == .badRequest)
        }
        #expect(h.ax.setFrames.isEmpty)
        await h.service.stop()
    }

    @Test func testSnapWhenUntrustedIsDenied() async throws {
        let h = try WindowsHarness(trusted: false)
        h.windows.windowsList = [WindowsTestFixtures.window(id: 90)]
        await h.start()
        _ = await h.slice()
        let err = await macThrownError {
            try await h.call("windows.snap", #"{"id":90,"rect":{"x":0,"y":0,"w":0.5,"h":1}}"#)
        }
        #expect(err?.code == .denied)
        #expect(h.ax.setFrames.isEmpty)
        await h.service.stop()
    }

    @Test func testActivationReEvaluatesTrustAndUnrelatedActionsIgnored() async throws {
        let h = try WindowsHarness(trusted: false)
        await h.start()
        #expect(try #require(await h.slice()).status == .denied)
        h.ax.isTrustedValue = true
        h.windows.windowsList = [WindowsTestFixtures.window(id: 95)]
        h.activate.yield()
        let okEnv = await h.slice { $0.status == .ok }
        #expect(okEnv?.status == .ok)
        #expect(try await h.call("app.launch", #"{"bundleId":"com.apple.Finder"}"#) == nil)
        await h.service.stop()
    }

    @Test func testStopCancelsPollLoop() async throws {
        let h = try WindowsHarness()
        h.clients.count = 1
        await h.start()
        _ = await h.windowsSlice()
        await h.waitForSleepers()
        await h.service.stop()
        let deadline = Date().addingTimeInterval(3)
        while h.clock.sleeperCount > 0 && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(h.clock.sleeperCount == 0)
        let before = h.windows.listCalls
        h.clock.advance(by: .seconds(10))
        try await Task.sleep(for: .milliseconds(50))
        #expect(h.windows.listCalls == before)
    }
}

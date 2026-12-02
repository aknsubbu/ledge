import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct CameraServiceTests {
    @Test func testStartPublishesLoadingThenState() async throws {
        let h = try CameraHarness(deviceIDs: [101], running: [])
        defer { h.cleanup() }
        let updates = await h.hub.subscribe()
        await h.start()

        var statuses: [SliceStatus] = []
        for await u in updates where u.name == "camera" {
            statuses.append(u.envelope.status)
            if u.envelope.status == .ok { break }
        }
        #expect(statuses.first == .loading)
        let slice = try #require(await h.camera())
        #expect(slice.inUse == false)
        await h.service.stop()
    }

    @Test func testInUseTrueWhenAnyDeviceRunning() async throws {
        let h = try CameraHarness(deviceIDs: [101, 102], running: [102])
        defer { h.cleanup() }
        await h.start()

        let slice = try #require(await h.camera())
        #expect(slice.inUse == true)
        await h.service.stop()
    }

    @Test func testInUseFalseWhenIdle() async throws {
        let h = try CameraHarness(deviceIDs: [101, 102], running: [])
        defer { h.cleanup() }
        await h.start()

        let slice = try #require(await h.camera())
        #expect(slice.inUse == false)
        await h.service.stop()
    }

    @Test func testNoDevicesIsUnavailable() async throws {
        let h = try CameraHarness(deviceIDs: [], running: [])
        defer { h.cleanup() }
        await h.start()

        let env = try #require(await h.slice())
        #expect(env.status == .unavailable)
        #expect(env.message == "No camera found")
        #expect(env.data == nil)
        await h.service.stop()
    }

    @Test func testHotplugRequeriesDevices() async throws {
        let h = try CameraHarness(deviceIDs: [], running: [])
        defer { h.cleanup() }
        await h.start()

        let initial = try #require(await h.slice())
        #expect(initial.status == .unavailable)
        let initialQueries = h.monitor.deviceQueryCount

        // Camera plugged in and active
        h.monitor.devices = [201]
        h.monitor.runningDevices = [201]
        h.monitor.emitChange()

        let plugged = try #require(await h.camera { $0.status == .ok && $0.decoded(CameraSlice.self)?.inUse == true })
        #expect(plugged.inUse == true)
        #expect(h.monitor.deviceQueryCount > initialQueries)

        // Camera unplugged
        h.monitor.devices = []
        h.monitor.runningDevices = []
        h.monitor.emitChange()

        let unplugged = try #require(await h.slice { $0.status == .unavailable })
        #expect(unplugged.message == "No camera found")
        await h.service.stop()
    }

    @Test func testListenerChangeRepublishes() async throws {
        let h = try CameraHarness(deviceIDs: [101], running: [])
        defer { h.cleanup() }
        await h.start()

        let initial = try #require(await h.camera())
        #expect(initial.inUse == false)

        h.monitor.runningDevices = [101]
        h.monitor.emitChange()

        let active = try #require(await h.camera { $0.decoded(CameraSlice.self)?.inUse == true })
        #expect(active.inUse == true)

        h.monitor.runningDevices = []
        h.monitor.emitChange()

        let idle = try #require(await h.camera { $0.decoded(CameraSlice.self)?.inUse == false })
        #expect(idle.inUse == false)
        await h.service.stop()
    }
}

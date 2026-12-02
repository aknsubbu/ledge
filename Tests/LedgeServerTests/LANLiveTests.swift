import Foundation
import Testing
import LedgeProto
import LedgeCore
@testable import LedgeServer

@Suite(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
struct LANLiveTests {
    @Test func testBindsOnlyPrivateInterfaceAddresses() async throws {
        let clock = SystemClock()
        let paths = try makeTestPaths()
        let hub = Hub(paths: paths, clock: clock)
        let registry = ListenerRegistry(hub: hub, token: nil, uiDir: nil, clock: clock, logger: NullLogger())
        let ifaces = SystemInterfaces()
        let expected = Set(InterfaceSelector.eligible(ifaces.current()).map(\.address))

        var s = SettingsSlice.defaults
        s.ui.mode = .network
        s.lan.port = 47899
        await hub.updateSettings(s)

        let svc = LANService(registry: registry, interfaces: ifaces, path: NWPathMonitorAdapter(), clock: clock)
        await svc.start(hub: hub)
        defer {
            Task {
                await svc.stop()
                await registry.removeAll()
            }
        }

        let result = try await ProcessCommandRunner().run("/usr/sbin/lsof", ["-nP", "-iTCP:47899", "-sTCP:LISTEN", "-Fn"], timeout: 5)
        let output = String(decoding: result.stdout, as: UTF8.self)
        let bound = output
            .split(separator: "\n")
            .filter { $0.hasPrefix("n") }
            .map { String($0.dropFirst()) }

        #expect(!bound.isEmpty || expected.isEmpty)
        for endpoint in bound {
            #expect(!endpoint.hasPrefix("*:"))
            #expect(!endpoint.hasPrefix("0.0.0.0:"))
            let host = endpoint.split(separator: ":").dropLast().joined(separator: ":")
                .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            #expect(InterfaceSelector.isPrivate(host))
        }
    }
}

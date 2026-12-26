import Foundation
import LedgeClaude
import LedgeCore
import LedgeMac
import LedgeProto
@testable import LedgeSystem
import Testing
@testable import LedgeApp

@Suite struct ServiceStartAuditTests {
    @Test func startsEveryServiceWithinTheBudget() async throws {
        let files = testHub()
        let clock = ManualClock()
        let hub = Hub(paths: files.paths, clock: clock)
        defer { try? FileManager.default.removeItem(at: hub.paths.appSupport) }

        // The production default scans ~/Dev. Use an isolated empty scan and a synthetic weather city.
        let settings = SettingsSlice(city: SettingsCity(label: "Test city", lat: 0, lon: 0), scanRoots: [])
        try FileManager.default.createDirectory(at: hub.paths.appSupport, withIntermediateDirectories: true)
        try JSONEncoder().encode(settings).write(to: hub.paths.appSupport.appendingPathComponent("settings.json"))
        let previousPoll = ProcessInfo.processInfo.environment["LEDGE_USAGE_POLL"]
        setenv("LEDGE_USAGE_POLL", "0", 1)
        defer {
            if let previousPoll { setenv("LEDGE_USAGE_POLL", previousPoll, 1) } else { unsetenv("LEDGE_USAGE_POLL") }
        }
        let shared = ClaudeShared(clock: clock)
        let services = Composition.makeServices(adapters: .init(
            claudeShared: shared,
            permissionQuery: FakePermissionQuery(),
            permissionOpener: FakePermissionOpener(),
            clock: clock,
            installer: InstallerService(
                settingsPath: hub.paths.appSupport.appendingPathComponent("claude-settings.json"),
                savedStatuslinePath: hub.paths.originalStatusline,
                shim: ShimPaths(hook: "/test/ledge-hook", statusline: "/test/ledge-statusline"),
                deployer: nil,
                clock: clock
            ),
            servers: ServerService(
                ports: UnavailablePortTable(), owners: LibprocOwnerResolver(), control: PosixProcessControl(),
                spawner: PosixSpawner(), opener: LedgeSystem.WorkspaceURLOpener(), logTail: FileLogTail(),
                clock: clock
            ),
            weather: WeatherService(http: OfflineWeather(), clock: clock),
            clipboard: ClipboardService(pasteboard: DeniedClipboard(), clock: clock),
            media: MediaService(providers: [], clock: clock)
        ))
        await hub.setServices(services)
        for service in services {
            let start = ContinuousClock.now
            await service.start(hub: hub)
            let elapsed = start.duration(to: .now)
            print("start \(service.name): \(elapsed / .milliseconds(1)) ms")
            // Generous enough for a busy machine; a start that waits on the system takes far longer.
            #expect(elapsed < .milliseconds(500), "\(service.name) startup took \(elapsed)")
        }

        #expect(await eventually {
            let snapshot = await hub.snapshot()
            return snapshot["clipboard"]?.status == .denied && snapshot["media"]?.status == .unavailable
                && snapshot["servers"]?.status == .error && snapshot["servers"]?.message?.isEmpty == false
                && snapshot["weather"]?.status == .error && snapshot["weather"]?.message?.isEmpty == false
                && snapshot["settings"]?.status == .ok && snapshot["appinfo"]?.status == .ok
        })
        for service in services.reversed() { await service.stop() }
    }
}

private struct OfflineWeather: HTTPFetching {
    func get(_ url: URL, timeout: Duration) async throws -> (Data, Int) { throw URLError(.notConnectedToInternet) }
}

private struct DeniedClipboard: PasteboardReading, PasteboardWriting {
    let changeCount = 0
    func snapshot() -> PasteboardSnapshot { PasteboardSnapshot(changeCount: 0, types: [], text: nil) }
    func access() -> PasteboardAccess { .denied }
    func write(_ text: String) -> Int { 0 }
    func write(png: Data) -> Int? { nil }
}

private struct UnavailablePortTable: PortTableReading {
    func listeners() async throws -> [Listener] { throw POSIXError(.EIO) }
}

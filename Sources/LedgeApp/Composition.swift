import Foundation
import LedgeCore
import LedgeSystem
import LedgeClaude
import LedgeMac
import LedgeServer

// FROZEN after T0.3 (index 2.2): the complete service list. Module tasks replace stub internals only;
// integration tasks (I1-I5) are the only ones that edit this file.
enum Composition {
    struct Adapters {
        var claudeShared = ClaudeShared.shared
        var permissionQuery: any PermissionQuerying = SystemPermissionQuery()
        var permissionOpener: any LedgeMac.URLOpening = PermissionSettingsOpener()
        var clock: any LedgeClock = SystemClock()
        var installer = InstallerService()
        var servers = ServerService()
        var weather = WeatherService()
        var clipboard = ClipboardService()
        var media = MediaService()
        var loopbackPort = ServerConfig.fromEnvironment().port
        var listeners: (any ListenerManaging)? = nil
        var sendToIPad: @Sendable (URL) async throws -> Void = { try await AirDrop.send($0) }
    }

    /// `ManagedSessionService` (C7) must stay BEFORE `TerminalService` (C5): C7 answers `claude.inject|interrupt|focusTerminal`
    /// only for sessions it manages and returns nil otherwise, so C5 serves the rest (index 3.7).
    static func makeServices(adapters: Adapters = Adapters()) -> [LedgeService] {
        [
            // settings, layout, modes, notes (B7): first, so every other service sees loaded settings
            SettingsService(),
            // system (B1-B6)
            SystemStatsService(), ProcessService(), adapters.servers, RepoService(), adapters.weather, PowerService(),
            // claude (C2-C7)
            ClaudeService(shared: adapters.claudeShared),
            UsageService(shared: adapters.claudeShared), adapters.installer,
            ManagedSessionService(shared: adapters.claudeShared), TerminalService(shared: adapters.claudeShared), ReaperService(),
            // native mac (N1-N6)
            CalendarService(), AudioService(), DisplayService(), PowerActionsService(), WindowsService(), AppLauncherService(),
            CaptureService(), adapters.clipboard, CameraService(), adapters.media, FocusService(), DictationService(),
            // app level (I1, I4) and LAN (L1)
            PermissionsService(query: adapters.permissionQuery, opener: adapters.permissionOpener, clock: adapters.clock),
            AppInfoService(port: adapters.loopbackPort, clock: adapters.clock, agentConnections: { [installer = adapters.installer] in
                await installer.agentConnections()
            }),
            ModesService(), CanvasService(), LANService(registry: adapters.listeners, share: adapters.sendToIPad),
        ]
    }

    /// C2 replaces this with the real `IngestHandling` (via I3).
    static func ingestHandler() -> IngestHandling { NullIngestHandler() }
}

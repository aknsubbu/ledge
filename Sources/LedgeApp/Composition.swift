import LedgeCore
import LedgeSystem
import LedgeClaude
import LedgeMac
import LedgeServer

// FROZEN after T0.3 (index 2.2): the complete service list. Module tasks replace stub internals only;
// integration tasks (I1-I5) are the only ones that edit this file.
enum Composition {
    /// `ManagedSessionService` (C7) must stay BEFORE `TerminalService` (C5): C7 answers `claude.inject|interrupt|focusTerminal`
    /// only for sessions it manages and returns nil otherwise, so C5 serves the rest (index 3.7).
    static func services() -> [LedgeService] {
        [
            // settings, layout, modes, notes (B7): first, so every other service sees loaded settings
            SettingsService(),
            // system (B1-B6)
            SystemStatsService(), ProcessService(), ServerService(), RepoService(), WeatherService(), PowerService(),
            // claude (C2-C7)
            ClaudeService(), UsageService(), InstallerService(), ManagedSessionService(), TerminalService(), ReaperService(),
            // native mac (N1-N6)
            CalendarService(), AudioService(), DisplayService(), PowerActionsService(), WindowsService(), AppLauncherService(),
            CaptureService(), ClipboardService(), CameraService(), MediaService(), FocusService(), DictationService(),
            // app level (I1, I4) and LAN (L1)
            PermissionsService(), AppInfoService(), ModesService(), CanvasService(), LANService(),
        ]
    }

    /// C2 replaces this with the real `IngestHandling` (via I3).
    static func ingestHandler() -> IngestHandling { NullIngestHandler() }
}

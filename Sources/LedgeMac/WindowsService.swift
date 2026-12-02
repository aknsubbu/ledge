import AppKit
import CoreGraphics
import Foundation
import LedgeCore
import LedgeProto

/// Publishes the `windows` slice (for the target display, excluding Ledge's own windows) and handles `windows.snap`.
/// Polls every 2 s only while `clientCount() >= 1` and Accessibility is trusted.
public final class WindowsService: LedgeService {
    static let deniedMessage = "Accessibility access denied — enable Ledge in System Settings › Privacy & Security › Accessibility"

    public let name = "windows"
    private let engine: WindowsEngine
    private let hubBridge: HubBridge?

    public convenience init() {
        let bridge = HubBridge()
        self.init(
            windows: CGWindowListing(),
            screens: NSScreenProvider(),
            ax: AXWindowAccessor(),
            settings: bridge,
            ledgePid: ProcessInfo.processInfo.processIdentifier,
            clientCount: { await bridge.connectedClients() },
            clock: SystemClock(),
            activations: Self.appActivations(),
            hubBridge: bridge
        )
    }

    public init(
        windows: WindowListing,
        screens: ScreenProviding,
        ax: WindowAccessing,
        settings: WindowsSettingsReading,
        ledgePid: Int32,
        clientCount: @escaping @Sendable () async -> Int,
        clock: LedgeClock,
        activations: AsyncStream<Void> = AsyncStream { $0.finish() }
    ) {
        self.hubBridge = nil
        self.engine = WindowsEngine(
            windows: windows,
            screens: screens,
            ax: ax,
            settings: settings,
            ledgePid: ledgePid,
            clientCount: clientCount,
            clock: clock,
            activations: activations
        )
    }

    private init(
        windows: WindowListing,
        screens: ScreenProviding,
        ax: WindowAccessing,
        settings: WindowsSettingsReading,
        ledgePid: Int32,
        clientCount: @escaping @Sendable () async -> Int,
        clock: LedgeClock,
        activations: AsyncStream<Void>,
        hubBridge: HubBridge
    ) {
        self.hubBridge = hubBridge
        self.engine = WindowsEngine(
            windows: windows,
            screens: screens,
            ax: ax,
            settings: settings,
            ledgePid: ledgePid,
            clientCount: clientCount,
            clock: clock,
            activations: activations
        )
    }

    public func start(hub: Hub) async {
        hubBridge?.attach(hub)
        await engine.start(hub: hub)
    }

    public func stop() async { await engine.stop() }

    public func handle(action: String, params: Data) async throws -> Data? {
        try await engine.handle(action: action, params: params)
    }

    private static func appActivations() -> AsyncStream<Void> {
        AsyncStream { cont in
            let token = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: nil
            ) { _ in cont.yield() }
            cont.onTermination = { _ in NotificationCenter.default.removeObserver(token) }
        }
    }
}

private final class HubBridge: WindowsSettingsReading, @unchecked Sendable {
    private let lock = NSLock()
    private weak var hub: Hub?

    func attach(_ hub: Hub) { lock.withLock { self.hub = hub } }

    func windowsTarget() async -> String? {
        let hub = lock.withLock { self.hub }
        return await hub?.settings().display.windowsTarget
    }

    func connectedClients() async -> Int {
        let hub = lock.withLock { self.hub }
        return await hub?.connectedClients ?? 0
    }
}

private actor WindowsEngine {
    private static let pollInterval: Duration = .seconds(2)

    private let windows: WindowListing
    private let screens: ScreenProviding
    private let ax: WindowAccessing
    private let settings: WindowsSettingsReading
    private let ledgePid: Int32
    private let clientCount: @Sendable () async -> Int
    private let clock: LedgeClock
    private let activations: AsyncStream<Void>

    private var hub: Hub?
    private var tasks: [Task<Void, Never>] = []
    private var running = false
    private var lastPublishedDenied = false

    init(
        windows: WindowListing,
        screens: ScreenProviding,
        ax: WindowAccessing,
        settings: WindowsSettingsReading,
        ledgePid: Int32,
        clientCount: @escaping @Sendable () async -> Int,
        clock: LedgeClock,
        activations: AsyncStream<Void>
    ) {
        self.windows = windows
        self.screens = screens
        self.ax = ax
        self.settings = settings
        self.ledgePid = ledgePid
        self.clientCount = clientCount
        self.clock = clock
        self.activations = activations
    }

    func start(hub: Hub) async {
        guard !running else { return }
        running = true
        self.hub = hub
        lastPublishedDenied = false
        await hub.publish("windows", status: .loading, message: nil, data: Optional<WindowsSlice>.none)

        let clock = self.clock
        let clientCount = self.clientCount
        let activations = self.activations
        let settingsStream = await hub.settingsChanges()

        tasks = [
            Task { [weak self] in
                await self?.refresh()
                while !Task.isCancelled {
                    do { try await clock.sleep(for: Self.pollInterval) } catch { return }
                    if await clientCount() >= 1 {
                        await self?.refresh()
                    }
                }
            },
            Task { [weak self] in
                for await _ in activations { await self?.refresh() }
            },
            Task { [weak self] in
                for await _ in settingsStream { await self?.refresh() }
            },
        ]
    }

    func stop() {
        running = false
        for t in tasks { t.cancel() }
        tasks = []
    }

    func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "windows.snap":
            try await handleSnap(params: params)
            return Data("{}".utf8)
        case "permissions.request":
            // Observer only: re-query Accessibility trust while PermissionsService handles the prompt.
            if let req = try? JSONDecoder().decode(PermissionKindBox.self, from: params), req.kind == "accessibility" {
                Task { await self.refresh() }
            }
            return nil
        default:
            return nil
        }
    }

    private struct PermissionKindBox: Decodable { var kind: String }

    private func handleSnap(params: Data) async throws {
        let p: WindowsSnapParams
        do { p = try JSONDecoder().decode(WindowsSnapParams.self, from: params) } catch {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
        guard Self.isValidSnapRect(p.rect) else {
            throw LedgeError(code: .badRequest, message: "invalid snap rect")
        }
        guard ax.isTrusted else {
            throw LedgeError(code: .denied, message: WindowsService.deniedMessage)
        }

        // Re-read the window list at execution time so a stale ID never moves a different window.
        let allWindows = windows.windows()
        guard let targetWindow = allWindows.first(where: { Self.isEligibleWindow($0, ledgePid: ledgePid) && $0.id == p.id }) else {
            throw LedgeError(code: .notFound, message: "Window not found")
        }
        if ax.isFullscreen(targetWindow) == true {
            throw LedgeError(code: .unsupported, message: "Cannot snap a fullscreen window")
        }

        let allScreens = screens.screens()
        let primaryH = screens.primaryHeight
        let targetName = await settings.windowsTarget()
        let ledgeScreenIDs = WindowsSnapGeometry.screenIDsHostingLedge(
            windows: allWindows,
            ledgePid: ledgePid,
            screens: allScreens,
            primaryHeight: primaryH
        )
        guard let targetScreen = WindowsSnapGeometry.targetScreen(
            named: targetName,
            screens: allScreens,
            ledgeScreenIDs: ledgeScreenIDs
        ) else {
            throw LedgeError(code: .unavailable, message: "No display available")
        }

        let fractionRect = CGRect(x: p.rect.x, y: p.rect.y, width: p.rect.w, height: p.rect.h)
        let axRect = WindowsSnapGeometry.axRect(fractions: fractionRect, screen: targetScreen, primaryHeight: primaryH)
        do {
            try ax.setFrame(axRect, of: targetWindow)
        } catch let e as LedgeError {
            throw e
        } catch {
            throw LedgeError(code: .internal, message: "Could not move or resize window")
        }
        await refresh()
    }

    private func refresh() async {
        guard running, let hub else { return }
        guard ax.isTrusted else {
            if !lastPublishedDenied {
                lastPublishedDenied = true
                await hub.publish("windows", status: .denied, message: WindowsService.deniedMessage, data: Optional<WindowsSlice>.none)
            }
            return
        }
        lastPublishedDenied = false

        let allWindows = windows.windows()
        let allScreens = screens.screens()
        let primaryH = screens.primaryHeight
        let targetName = await settings.windowsTarget()
        let ledgeScreenIDs = WindowsSnapGeometry.screenIDsHostingLedge(
            windows: allWindows,
            ledgePid: ledgePid,
            screens: allScreens,
            primaryHeight: primaryH
        )
        guard let target = WindowsSnapGeometry.targetScreen(
            named: targetName,
            screens: allScreens,
            ledgeScreenIDs: ledgeScreenIDs
        ) else {
            await hub.publish("windows", status: .unavailable, message: "No display available", data: Optional<WindowsSlice>.none)
            return
        }

        let axScreenFrame = WindowsSnapGeometry.axFrame(of: target, primaryHeight: primaryH)
        let mapped: [LedgeProto.WindowInfo] = allWindows.compactMap { w in
            guard Self.isEligibleWindow(w, ledgePid: ledgePid) else { return nil }
            let center = CGPoint(x: w.frame.midX, y: w.frame.midY)
            guard axScreenFrame.contains(center) else { return nil }
            let axTitle = ax.title(of: w)
            let title = (axTitle?.isEmpty == false) ? axTitle! : w.app
            return LedgeProto.WindowInfo(
                id: w.id,
                app: w.app,
                title: title,
                x: w.frame.minX - axScreenFrame.minX,
                y: w.frame.minY - axScreenFrame.minY,
                w: w.frame.width,
                h: w.frame.height,
                frontmost: w.frontmost
            )
        }

        let slice = WindowsSlice(
            screen: WindowsScreen(w: target.frame.width, h: target.frame.height),
            windows: mapped
        )
        await hub.publish("windows", status: .ok, message: nil, data: slice)
    }

    private static func isEligibleWindow(_ w: NativeWindowInfo, ledgePid: Int32) -> Bool {
        w.layer == 0 && w.onScreen && w.frame.width > 80 && w.frame.height > 80 && w.pid != ledgePid
    }

    private static func isValidSnapRect(_ r: SnapRect) -> Bool {
        r.x.isFinite && r.y.isFinite && r.w.isFinite && r.h.isFinite
            && r.x >= 0 && r.x <= 1
            && r.y >= 0 && r.y <= 1
            && r.w > 0 && r.h > 0
            && (r.x + r.w) <= 1.0001
            && (r.y + r.h) <= 1.0001
    }
}

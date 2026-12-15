import AppKit
import LedgeCore
import LedgeProto
import LedgeServer

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let hub: Hub
    private let server: LedgeServer
    private let services: [LedgeService]
    private let logger: LedgeLogging
    private let framesURL: URL
    private var window: WebWindow?
    private var displayTarget: String?
    private var menu: MenuBarController?
    private var settingsTask: Task<Void, Never>?
    private var slicesTask: Task<Void, Never>?
    private var menuRefresh: Timer?
    private var startup: Task<Void, Never>?
    private var terminating = false
    private var notificationsEnabled = false
    private var usage: UsageSlice?
    private var claude: ClaudeSlice?
    private let notifications = NotificationController()
    private let loginItem = LoginItemController()
    private lazy var hotkey = HotKeyController { [weak self] in
        guard let self else { return }
        if window?.isVisible == true { window?.hide() } else { openWindow()?.show() }
    }
    private lazy var uiMode = UIModeController(show: { [weak self] in self?.openWindow()?.show() },
                                               hide: { [weak self] in self?.window?.hide() },
                                               setPolicy: { _ = NSApp.setActivationPolicy($0) })

    var isWindowVisible: Bool { window?.isVisible == true }

    /// For services, which are built before the delegate exists.
    nonisolated static func windowIsShowing() async -> Bool {
        await MainActor.run { (NSApp?.delegate as? AppDelegate)?.isWindowVisible == true }
    }

    init(hub: Hub, server: LedgeServer, services: [LedgeService], logger: LedgeLogging, paths: Paths) {
        self.hub = hub
        self.server = server
        self.services = services
        self.logger = logger
        framesURL = paths.appSupport.appendingPathComponent("window-frames.json")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        startup = Task {
            await hub.setServices(services)
            for service in services {
                guard !Task.isCancelled else { return }
                await service.start(hub: hub)
            }
            guard !Task.isCancelled else { return }
            do {
                try await server.start()
            } catch {
                logger.log(.error, "cannot start servers: \(error)")
                exit(1)
            }
            guard !Task.isCancelled else { return }
            startChrome()
        }
    }

    private func startChrome() {
        menu = MenuBarController { [weak self] in self?.perform($0) }
        settingsTask = Task {
            let changes = await hub.settingsChanges()
            apply(await hub.settings())
            for await settings in changes { apply(settings) }
        }
        slicesTask = Task {
            let updates = await hub.subscribe()
            let snapshot = await hub.snapshot()
            var revisions = snapshot.mapValues(\.rev)
            for (name, envelope) in snapshot { consume(name, envelope) }
            for await update in updates {
                guard update.envelope.rev > revisions[update.name, default: 0] else { continue }
                revisions[update.name] = update.envelope.rev
                consume(update.name, update.envelope)
            }
        }
        menuRefresh = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMenu() }
        }
    }

    private func apply(_ settings: SettingsSlice) {
        displayTarget = settings.display.target
        window?.setTarget(displayTarget)
        uiMode.apply(settings)
        menu?.update(mode: settings.ui.mode)
        hotkey.update(settings.hotkey)
        if settings.notifications && !notificationsEnabled { notifications.requestAuthorization() }
        notificationsEnabled = settings.notifications
        do { try loginItem.apply(settings.launchAtLogin) }
        catch { logger.log(.warn, "could not update launch at login: \(error)") }
    }

    private func consume(_ name: String, _ envelope: AnySliceEnvelope) {
        switch name {
        case "usage":
            usage = decode(envelope)
        case "claude":
            claude = decode(envelope)
            if let claude { notifications.apply(claude: claude, enabled: notificationsEnabled, windowIsKey: window?.isKey == true) }
        case "timer":
            if let timer: TimerSlice = decode(envelope) { notifications.apply(timer: timer, enabled: notificationsEnabled) }
        default:
            return
        }
        refreshMenu()
    }

    private func refreshMenu() { menu?.update(usage: usage, claude: claude) }

    private func decode<T: Decodable>(_ envelope: AnySliceEnvelope?) -> T? {
        guard let envelope, envelope.status == .ok, let data = envelope.data,
              let bytes = try? JSONEncoder().encode(data) else { return nil }
        return try? JSONDecoder().decode(T.self, from: bytes)
    }

    private func openWindow() -> WebWindow? {
        if let window { return window }
        // The UI exchanges the fragment token for a cookie, then strips the fragment.
        guard let url = URL(string: "http://127.0.0.1:\(server.port)/#token=\(server.token)") else { return nil }
        let window = WebWindow(url: url, framesURL: framesURL)
        window.setTarget(displayTarget)
        self.window = window
        return window
    }

    private func perform(_ command: MenuBarController.Command) {
        switch command {
        case .show: openWindow()?.show()
        case .settings: openWindow()?.showSettings(pairing: false)
        case .pair: openWindow()?.showSettings(pairing: true)
        case .fullscreen:
            let window = openWindow()
            window?.show()
            window?.toggleFullScreen()
        case .mode(let mode):
            Task {
                var settings = await hub.settings()
                settings.ui.mode = mode
                do {
                    _ = try await hub.perform(action: "settings.set", params: JSONEncoder().encode(SettingsSetParams(settings)))
                } catch {
                    logger.log(.warn, "could not set UI mode: \(error)")
                }
            }
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { window?.screensChanged() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminating else { return .terminateLater }
        terminating = true
        Task {
            let slice: ClaudeSlice? = decode(await hub.snapshot()["claude"])
            let count = slice?.approvals.filter { $0.state == .pending }.count ?? 0
            if QuitPolicy.needsConfirmation(pendingApprovals: count) {
                let alert = NSAlert()
                alert.messageText = "Quit Ledge?"
                alert.informativeText = "Pending approvals will fall back to the terminal."
                alert.addButton(withTitle: "Keep Ledge Open")
                alert.addButton(withTitle: "Quit")
                NSApp.activate(ignoringOtherApps: true)
                guard alert.runModal() == .alertSecondButtonReturn else {
                    terminating = false
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
            }
            await shutDown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// SIGTERM (`kill`, a rebuild) gets the same clean stop as Quit, without the question: nobody is there to
    /// answer it, and services with helper processes must stop them.
    func terminateForSignal() {
        guard !terminating else { return }
        terminating = true
        Task {
            await shutDown()
            exit(0)
        }
    }

    private func shutDown() async {
        startup?.cancel()
        await startup?.value
        settingsTask?.cancel()
        slicesTask?.cancel()
        menuRefresh?.invalidate()
        hotkey.stop()
        for service in services.reversed() { await service.stop() }
        await server.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows, menu != nil { openWindow()?.show() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

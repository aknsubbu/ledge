import AppKit
import Foundation
import LedgeCore
import LedgeProto

/// Publishes the `focus` slice and handles `focus.set` by running the configured Shortcuts via `/usr/bin/shortcuts`.
/// Because Focus state is unreadable without Full Disk Access, `on` defaults to `nil` until the first successful
/// `focus.set` (or a non-nil value from `FocusStateReading`).
public final class FocusService: LedgeService {
    public let name = "focus"
    private let engine: FocusEngine
    private let hubBridge: HubFocusSettingsReader?

    public convenience init() {
        let bridge = HubFocusSettingsReader()
        self.init(
            runner: ProcessCommandRunner(),
            settings: bridge,
            state: NullFocusStateReader(),
            clock: SystemClock(),
            activations: Self.appActivations(),
            hubBridge: bridge
        )
    }

    public init(runner: CommandRunning, settings: FocusSettingsReading, state: FocusStateReading, clock: LedgeClock) {
        self.hubBridge = nil
        self.engine = FocusEngine(
            runner: runner,
            settings: settings,
            state: state,
            clock: clock,
            activations: AsyncStream { $0.finish() }
        )
    }

    internal init(
        runner: CommandRunning,
        settings: FocusSettingsReading,
        state: FocusStateReading,
        clock: LedgeClock,
        activations: AsyncStream<Void>,
        hubBridge: HubFocusSettingsReader? = nil
    ) {
        self.hubBridge = hubBridge
        self.engine = FocusEngine(
            runner: runner,
            settings: settings,
            state: state,
            clock: clock,
            activations: activations
        )
    }

    public func start(hub: Hub) async {
        hubBridge?.attach(hub)
        await engine.start(hub: hub)
    }

    public func stop() async {
        await engine.stop()
    }

    public func handle(action: String, params: Data) async throws -> Data? {
        try await engine.handle(action: action, params: params)
    }

    private static func appActivations() -> AsyncStream<Void> {
        AsyncStream { cont in
            let token = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: nil
            ) { _ in
                cont.yield()
            }
            cont.onTermination = { _ in NotificationCenter.default.removeObserver(token) }
        }
    }
}

private actor FocusEngine {
    private static let shortcutsExe = "/usr/bin/shortcuts"
    private static let commandTimeout: TimeInterval = 10
    private static let refreshInterval: Duration = .seconds(60)
    private static let unconfiguredMessage = "Set Focus shortcut names in Settings on the Mac"

    private let runner: CommandRunning
    private let settings: FocusSettingsReading
    private let state: FocusStateReading
    private let clock: LedgeClock
    private let activations: AsyncStream<Void>

    private var hub: Hub?
    private var tasks: [Task<Void, Never>] = []
    private var running = false
    private var seq = 0
    private var hasRefreshed = false
    private var configuredNames: (on: String, off: String)?
    private var optimisticOn: Bool?

    init(
        runner: CommandRunning,
        settings: FocusSettingsReading,
        state: FocusStateReading,
        clock: LedgeClock,
        activations: AsyncStream<Void>
    ) {
        self.runner = runner
        self.settings = settings
        self.state = state
        self.clock = clock
        self.activations = activations
    }

    func start(hub: Hub) async {
        guard !running else { return }
        running = true
        self.hub = hub
        await hub.publish("focus", status: .loading, message: nil, data: Optional<FocusSlice>.none)

        let clock = self.clock
        let activations = self.activations
        let settingsStream = await hub.settingsChanges()

        tasks = [
            Task { [weak self] in
                await self?.refresh()
                while !Task.isCancelled {
                    do { try await clock.sleep(for: Self.refreshInterval) } catch { return }
                    await self?.refresh()
                }
            },
            Task { [weak self] in
                for await _ in activations {
                    await self?.refresh()
                }
            },
            Task { [weak self] in
                for await _ in settingsStream {
                    await self?.refresh()
                }
            },
        ]
    }

    func stop() {
        running = false
        for t in tasks { t.cancel() }
        tasks = []
    }

    func handle(action: String, params: Data) async throws -> Data? {
        guard action == "focus.set" else { return nil }
        let p: FocusSetParams
        do {
            p = try JSONDecoder().decode(FocusSetParams.self, from: params)
        } catch {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }

        if !hasRefreshed {
            await refresh()
        }
        guard let names = configuredNames else {
            throw LedgeError(code: .unsupported, message: Self.unconfiguredMessage)
        }

        let targetName = p.on ? names.on : names.off
        let result: CommandResult
        do {
            result = try await runner.run(Self.shortcutsExe, ["run", targetName], timeout: Self.commandTimeout)
        } catch CommandError.timedOut {
            throw LedgeError(code: .unavailable, message: "Shortcut timed out after 10 s")
        } catch CommandError.launchFailed {
            throw LedgeError(code: .unavailable, message: "shortcuts command unavailable")
        } catch {
            throw LedgeError(code: .internal, message: "Could not run shortcut")
        }

        guard result.status == 0 else {
            let msg = Self.firstStderrLine(result.stderr) ?? "shortcuts exited with status \(result.status)"
            throw LedgeError(code: .internal, message: msg)
        }

        optimisticOn = p.on
        await refresh()
        return Data("{}".utf8)
    }

    private func refresh() async {
        guard running, let hub else { return }
        seq += 1
        let mine = seq

        let raw = await settings.shortcuts()
        let onName = raw.on?.trimmingCharacters(in: .whitespacesAndNewlines)
        let offName = raw.off?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let onName, !onName.isEmpty, let offName, !offName.isEmpty else {
            guard running, mine == seq else { return }
            hasRefreshed = true
            configuredNames = nil
            await hub.publish(
                "focus",
                status: .unavailable,
                message: Self.unconfiguredMessage,
                data: FocusSlice(supported: false, on: nil)
            )
            return
        }

        let listResult: CommandResult
        do {
            listResult = try await runner.run(Self.shortcutsExe, ["list"], timeout: Self.commandTimeout)
        } catch CommandError.timedOut {
            guard running, mine == seq else { return }
            hasRefreshed = true
            configuredNames = nil
            await hub.publish(
                "focus",
                status: .unavailable,
                message: "Shortcut list timed out after 10 s",
                data: FocusSlice(supported: false, on: nil)
            )
            return
        } catch CommandError.launchFailed {
            guard running, mine == seq else { return }
            hasRefreshed = true
            configuredNames = nil
            await hub.publish(
                "focus",
                status: .unavailable,
                message: "shortcuts command unavailable",
                data: FocusSlice(supported: false, on: nil)
            )
            return
        } catch {
            guard running, mine == seq else { return }
            hasRefreshed = true
            configuredNames = nil
            await hub.publish(
                "focus",
                status: .unavailable,
                message: "Could not list shortcuts",
                data: FocusSlice(supported: false, on: nil)
            )
            return
        }

        guard listResult.status == 0 else {
            guard running, mine == seq else { return }
            hasRefreshed = true
            configuredNames = nil
            let msg = Self.firstStderrLine(listResult.stderr) ?? "shortcuts exited with status \(listResult.status)"
            await hub.publish(
                "focus",
                status: .unavailable,
                message: msg,
                data: FocusSlice(supported: false, on: nil)
            )
            return
        }

        let available = Self.parseShortcutList(listResult.stdout)
        guard available.contains(onName), available.contains(offName) else {
            guard running, mine == seq else { return }
            hasRefreshed = true
            configuredNames = nil
            await hub.publish(
                "focus",
                status: .unavailable,
                message: Self.unconfiguredMessage,
                data: FocusSlice(supported: false, on: nil)
            )
            return
        }

        let readerOn = await state.current()
        guard running, mine == seq else { return }
        hasRefreshed = true
        configuredNames = (on: onName, off: offName)
        let effectiveOn = readerOn ?? optimisticOn
        await hub.publish(
            "focus",
            status: .ok,
            message: nil,
            data: FocusSlice(supported: true, on: effectiveOn)
        )
    }

    static func parseShortcutList(_ data: Data) -> Set<String> {
        let raw = String(decoding: data, as: UTF8.self)
        let names = raw
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Set(names)
    }

    private static func firstStderrLine(_ data: Data) -> String? {
        String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }
}

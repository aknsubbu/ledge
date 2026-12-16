import Foundation
import LedgeProto

/// `settings`, `layout`, `modes`, `note` and `timer` slices and their actions (plan W2 B7).
/// Files live in `paths.appSupport`; every write persists first, then publishes.
public final class SettingsService: LedgeService {
    public let name = "settings"
    private let engine: Engine

    public init() {
        engine = Engine(clock: SystemClock(), migration: SettingsMigration(), logger: StderrLogger(minimum: .warn))
    }

    /// Tests inject a `ManualClock`, a migration table and a logger.
    public init(clock: any LedgeClock, migrations: SettingsMigration = SettingsMigration(), logger: LedgeLogging = NullLogger()) {
        engine = Engine(clock: clock, migration: migrations, logger: logger)
    }

    public func start(hub: Hub) async { await engine.start(hub: hub) }
    public func stop() async { await engine.stop() }
    public func handle(action: String, params: Data) async throws -> Data? {
        try await engine.handle(action: action, params: params)
    }

    /// For I4's modes runner. Unknown ids are ignored.
    public func setActiveMode(_ id: String?) async { await engine.setActiveMode(id) }
}

private actor Engine {
    static let noteLimitBytes = 1_048_576

    private let clock: any LedgeClock
    private let migration: SettingsMigration
    private let logger: LedgeLogging
    private var hub: Hub?
    private var settings = SettingsDefaults.settings
    private var layout = SettingsDefaults.layout
    private var modes = SettingsDefaults.modes
    private var note = ""
    private var timer = TimerSlice(durationSec: SettingsDefaults.timerDurationSec, state: .idle)
    private var timerTask: Task<Void, Never>?
    /// settings.json is from a newer Ledge: it is left untouched and settings.set is refused.
    private var settingsFromNewer = false

    init(clock: any LedgeClock, migration: SettingsMigration, logger: LedgeLogging) {
        self.clock = clock
        self.migration = migration
        self.logger = logger
    }

    // MARK: lifecycle

    func start(hub: Hub) async {
        self.hub = hub
        await loadSettings(hub)
        loadLayout(hub)
        loadModes(hub)
        loadNote(hub)
        await loadTimer(hub)
        await publishTimer(hub)
        await publishModes(hub)
        await publishLayout(hub)
        await publishNote(hub)
    }

    func stop() {
        timerTask?.cancel()
        timerTask = nil
    }

    // MARK: loading

    private func loadSettings(_ hub: Hub) async {
        let raw: JSONValue? = hub.config.read("settings.json", default: nil)
        guard let raw else {
            await publishSettings(hub)
            return
        }
        // Read the version without JSONValue.intValue (it traps on out-of-range doubles). Versions start at 1,
        // so the migration loop below is bounded by currentVersion and cannot run from Int.min.
        guard let version = Self.fileVersion(raw), version >= 1 else {
            settings = SettingsDefaults.settings
            await hub.publish("settings", status: .error, message: "settings.json has no valid version", data: SettingsSlice?.none)
            await hub.updateSettings(settings)
            return
        }
        if version > migration.currentVersion {
            settingsFromNewer = true
            await hub.publish("settings", status: .error, message: "settings.json is from a newer Ledge", data: SettingsSlice?.none)
            return
        }
        do {
            let migrated = try migration.migrate(raw, from: version)
            let decoded = try Self.decode(migrated, as: SettingsSlice.self)
            if let problem = SettingsValidation.check(decoded, currentVersion: migration.currentVersion) {
                throw LedgeError(code: .badRequest, message: problem)
            }
            settings = decoded
            if version < migration.currentVersion {
                try hub.config.write(settings, to: "settings.json")
            }
            await publishSettings(hub)
        } catch {
            // Invalid on disk: keep the file for the user to fix, run on defaults, say why.
            settings = SettingsDefaults.settings
            let message = (error as? LedgeError)?.message ?? "settings.json is invalid"
            await hub.publish("settings", status: .error, message: message, data: SettingsSlice?.none)
        }
        await hub.updateSettings(settings)
    }

    private func loadLayout(_ hub: Hub) {
        let stored: LayoutSlice? = hub.config.read("layout.json", default: nil)
        if let stored, SettingsValidation.checkLayout(stored) == nil { layout = stored }
    }

    private func loadModes(_ hub: Hub) {
        let stored: ModesSlice? = hub.config.read("modes.json", default: nil)
        guard let stored else { return }
        modes = stored
        if let active = modes.active, !modes.presets.contains(where: { $0.id == active }) { modes.active = nil }
    }

    private func loadNote(_ hub: Hub) {
        note = AtomicTextFile.read(hub.paths.appSupport.appendingPathComponent("notes.md")) ?? ""
    }

    /// A missing `version` means 1; anything that is not an integer is nil (invalid).
    private static func fileVersion(_ raw: JSONValue) -> Int? {
        switch raw["version"] {
        case nil: return 1
        case .int(let v)?: return v
        default: return nil
        }
    }

    private func loadTimer(_ hub: Hub) async {
        let stored: TimerSlice? = hub.config.read("timer.json", default: nil)
        guard let stored else { return }
        guard SettingsValidation.timerIsUsable(stored) else {
            logger.log(.warn, "timer.json has values out of range; ignoring it and starting idle")
            timer = TimerSlice(durationSec: SettingsDefaults.timerDurationSec, state: .idle)
            return
        }
        timer = stored
        guard timer.state == .running else { return }
        if nowSeconds() >= (timer.endsAt ?? 0) {
            await expireTimer(hub)
        } else {
            armTimer()
        }
    }

    // MARK: publishing

    private func publishSettings(_ hub: Hub) async {
        await hub.publish("settings", status: .ok, message: nil, data: settings)
        await hub.updateSettings(settings)
    }

    private func publishLayout(_ hub: Hub) async {
        await hub.publish("layout", status: .ok, message: nil, data: layout)
    }

    private func publishModes(_ hub: Hub) async {
        await hub.publish("modes", status: .ok, message: nil, data: modes)
    }

    private func publishNote(_ hub: Hub) async {
        await hub.publish("note", status: .ok, message: nil, data: NoteSlice(text: note))
    }

    private func publishTimer(_ hub: Hub) async {
        await hub.publish("timer", status: .ok, message: nil, data: timer)
    }

    // MARK: actions

    func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "settings.set": return try await setSettings(params)
        case "layout.set": return try await setLayout(params)
        case "note.set": return try await setNote(params)
        case "modes.setActive": return try await setActiveModeAction(params)
        case "timer.start": return try await startTimer(params)
        case "timer.pause": return try await pauseTimer()
        case "timer.reset": return try await resetTimer(params)
        default: return nil
        }
    }

    private func requireHub() throws -> Hub {
        guard let hub else { throw LedgeError(code: .internal, message: "settings service is not started") }
        return hub
    }

    private func setSettings(_ params: Data) async throws -> Data {
        let hub = try requireHub()
        let decoded: SettingsSetParams = try Self.decodeParams(params)
        if settingsFromNewer {
            throw LedgeError(code: .invalidState, message: "settings.json is from a newer Ledge; not overwriting it")
        }
        if let problem = SettingsValidation.check(decoded.settings, currentVersion: migration.currentVersion) {
            throw LedgeError(code: .badRequest, message: problem)
        }
        try persist { try hub.config.write(decoded.settings, to: "settings.json") }
        settings = decoded.settings
        await publishSettings(hub)
        return Data("{}".utf8)
    }

    private func setLayout(_ params: Data) async throws -> Data {
        let hub = try requireHub()
        let decoded: LayoutSlice = try Self.decodeParams(params)
        if let problem = SettingsValidation.checkLayout(decoded) {
            throw LedgeError(code: .badRequest, message: problem)
        }
        try persist { try hub.config.write(decoded, to: "layout.json") }
        layout = decoded
        await publishLayout(hub)
        return Data("{}".utf8)
    }

    private func setNote(_ params: Data) async throws -> Data {
        let hub = try requireHub()
        let decoded: NoteSetParams = try Self.decodeParams(params)
        guard decoded.text.utf8.count <= Self.noteLimitBytes else {
            throw LedgeError(code: .badRequest, message: "text: note is over 1 MiB")
        }
        let url = hub.paths.appSupport.appendingPathComponent("notes.md")
        try persist { try AtomicTextFile.write(decoded.text, to: url) }
        note = decoded.text
        await publishNote(hub)
        return Data("{}".utf8)
    }

    private func setActiveModeAction(_ params: Data) async throws -> Data {
        let decoded: ModesSetActiveParams = try Self.decodeParams(params)
        if let id = decoded.id, !modes.presets.contains(where: { $0.id == id }) {
            throw LedgeError(code: .badRequest, message: "id: no mode preset \"\(id)\"")
        }
        try await setActive(decoded.id)
        return Data("{}".utf8)
    }

    func setActiveMode(_ id: String?) async {
        guard id == nil || modes.presets.contains(where: { $0.id == id }) else { return }
        try? await setActive(id)
    }

    private func setActive(_ id: String?) async throws {
        let hub = try requireHub()
        var next = modes
        next.active = id
        try persist { try hub.config.write(next, to: "modes.json") }
        modes = next
        await publishModes(hub)
    }

    // MARK: timer

    private func startTimer(_ params: Data) async throws -> Data {
        let hub = try requireHub()
        let decoded: TimerStartParams = try Self.decodeParams(params)
        if let d = decoded.durationSec, !(1...SettingsValidation.timerMaxSec).contains(d) {
            throw LedgeError(code: .badRequest, message: "durationSec: must be 1...\(SettingsValidation.timerMaxSec)")
        }
        var next = timer
        let now = nowSeconds()
        switch timer.state {
        case .running:
            throw LedgeError(code: .invalidState, message: "timer is already running")
        case .paused:
            next.state = .running
            next.endsAt = try deadline(from: now, adding: timer.pausedRemainingSec ?? 0)
            next.pausedRemainingSec = nil
        case .idle, .done:
            let duration = decoded.durationSec ?? timer.durationSec
            next = TimerSlice(durationSec: duration, state: .running, endsAt: try deadline(from: now, adding: duration))
        }
        try persist { try hub.config.write(next, to: "timer.json") }
        timer = next
        armTimer()
        await publishTimer(hub)
        return Data("{}".utf8)
    }

    private func pauseTimer() async throws -> Data {
        let hub = try requireHub()
        guard timer.state == .running, let endsAt = timer.endsAt else {
            throw LedgeError(code: .invalidState, message: "timer is not running")
        }
        let next = TimerSlice(durationSec: timer.durationSec, state: .paused, endsAt: nil,
                              pausedRemainingSec: secondsUntil(endsAt))
        try persist { try hub.config.write(next, to: "timer.json") }
        timer = next
        timerTask?.cancel()
        timerTask = nil
        await publishTimer(hub)
        return Data("{}".utf8)
    }

    private func resetTimer(_ params: Data) async throws -> Data {
        let hub = try requireHub()
        let decoded: TimerResetParams = try Self.decodeParams(params)
        if let duration = decoded.durationSec {
            guard (60...10_800).contains(duration), duration.isMultiple(of: 60) else {
                throw LedgeError(code: .badRequest, message: "durationSec must be 1 to 180 whole minutes")
            }
            guard timer.state == .idle || timer.state == .done else {
                throw LedgeError(code: .invalidState, message: "Reset the timer before changing its length")
            }
        }
        let next = TimerSlice(durationSec: decoded.durationSec ?? timer.durationSec, state: .idle)
        try persist { try hub.config.write(next, to: "timer.json") }
        timer = next
        timerTask?.cancel()
        timerTask = nil
        await publishTimer(hub)
        return Data("{}".utf8)
    }

    /// Sleeps until `endsAt` on the injected clock, then expires the timer.
    private func armTimer() {
        timerTask?.cancel()
        guard let endsAt = timer.endsAt else { return }
        let remaining = secondsUntil(endsAt)
        let clock = self.clock
        timerTask = Task {
            do { try await clock.sleep(for: .seconds(remaining)) } catch { return }
            await self.timerDue()
        }
    }

    private func timerDue() async {
        guard let hub else { return }
        await expireTimer(hub)
    }

    /// Publishes `done` once; a no-op unless the timer is running and its deadline has passed.
    private func expireTimer(_ hub: Hub) async {
        guard timer.state == .running, nowSeconds() >= (timer.endsAt ?? Int.max) else { return }
        timer = TimerSlice(durationSec: timer.durationSec, state: .done)
        try? hub.config.write(timer, to: "timer.json")
        timerTask = nil
        await publishTimer(hub)
    }

    private func nowSeconds() -> Int { Int(clock.now().timeIntervalSince1970) }

    /// `base + seconds` as a unix time, or badRequest instead of an overflow trap.
    private func deadline(from base: Int, adding seconds: Int) throws -> Int {
        let (sum, overflow) = base.addingReportingOverflow(seconds)
        guard !overflow else { throw LedgeError(code: .badRequest, message: "durationSec: timer deadline overflows") }
        return sum
    }

    /// Whole seconds from now until `endsAt`, never negative and never overflowing.
    private func secondsUntil(_ endsAt: Int) -> Int {
        let (diff, overflow) = endsAt.subtractingReportingOverflow(nowSeconds())
        if overflow { return endsAt > 0 ? Int.max : 0 }
        return max(0, diff)
    }

    // MARK: errors

    /// Any write failure is `internal`; the caller changes its in-memory state only after this returns.
    private func persist(_ write: () throws -> Void) throws {
        do { try write() } catch {
            throw LedgeError(code: .internal, message: "could not write to disk")
        }
    }

    private static func decodeParams<T: Decodable>(_ params: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: params)
        } catch {
            throw LedgeError(code: .badRequest, message: describe(error))
        }
    }

    private static func decode<T: Decodable>(_ value: JSONValue, as: T.Type) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    /// `path: reason` built from the coding path, so the first failing field is named.
    static func describe(_ error: Error) -> String {
        guard let decoding = error as? DecodingError else { return "invalid value" }
        let context: DecodingError.Context
        switch decoding {
        case .keyNotFound(_, let c), .typeMismatch(_, let c), .valueNotFound(_, let c), .dataCorrupted(let c):
            context = c
        @unknown default:
            return "invalid value"
        }
        var path = ""
        for key in context.codingPath {
            if let index = key.intValue {
                path += "[\(index)]"
            } else {
                path += path.isEmpty ? key.stringValue : ".\(key.stringValue)"
            }
        }
        return path.isEmpty ? context.debugDescription : "\(path): \(context.debugDescription)"
    }
}

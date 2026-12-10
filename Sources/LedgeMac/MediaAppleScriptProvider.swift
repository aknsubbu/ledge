import AppKit
import Foundation
import LedgeCore
import LedgeProto

/// Executes AppleScript in-process on the main thread; maps `-1743` (not authorized) to `LedgeError(.denied)`.
public struct InProcessAppleScriptRunner: AppleScriptRunning {
    public init() {}

    public func run(_ source: String) throws -> String {
        let execute: @Sendable () -> Result<String, LedgeError> = {
            guard let script = NSAppleScript(source: source) else {
                return .failure(LedgeError(code: .internal, message: "Invalid AppleScript"))
            }
            var error: NSDictionary?
            let descriptor = script.executeAndReturnError(&error)
            if let error {
                let code = error[NSAppleScript.errorNumber] as? Int
                let msg = (error[NSAppleScript.errorMessage] as? String) ?? "AppleScript error"
                if code == -1743 {
                    return .failure(LedgeError(code: .denied, message: msg))
                }
                return .failure(LedgeError(code: .internal, message: msg))
            }
            return .success(descriptor.stringValue ?? "")
        }

        let result: Result<String, LedgeError>
        if Thread.isMainThread {
            result = execute()
        } else {
            result = DispatchQueue.main.sync(execute: execute)
        }
        return try result.get()
    }
}

/// Checks running applications via `NSRunningApplication`.
public struct WorkspaceRunningAppChecker: RunningAppChecking {
    public init() {}

    public func isRunning(_ bundleId: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty
    }
}

/// Polls `com.apple.Music` and `com.spotify.client` via AppleScript (only while running).
public final class AppleScriptProvider: NowPlayingProviding, @unchecked Sendable {
    public static let musicBundleId = "com.apple.Music"
    public static let spotifyBundleId = "com.spotify.client"
    private static let fieldSeparator = "\u{001F}"

    private let engine: AppleScriptEngine
    public let updates: AsyncStream<NowPlaying?>

    public convenience init() {
        let activations = AsyncStream<Void> { cont in
            let token = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: nil
            ) { _ in cont.yield(()) }
            cont.onTermination = { _ in
                NotificationCenter.default.removeObserver(token)
            }
        }
        self.init(
            scripts: InProcessAppleScriptRunner(),
            apps: WorkspaceRunningAppChecker(),
            clock: SystemClock(),
            activations: activations
        )
    }

    public convenience init(scripts: AppleScriptRunning, apps: RunningAppChecking, clock: LedgeClock) {
        let (never, _) = AsyncStream<Void>.makeStream()
        self.init(scripts: scripts, apps: apps, clock: clock, activations: never)
    }

    public init(
        scripts: AppleScriptRunning,
        apps: RunningAppChecking,
        clock: LedgeClock,
        activations: AsyncStream<Void>
    ) {
        let (stream, continuation) = AsyncStream<NowPlaying?>.makeStream(bufferingPolicy: .bufferingNewest(16))
        self.updates = stream
        self.engine = AppleScriptEngine(
            scripts: scripts,
            apps: apps,
            clock: clock,
            activations: activations,
            continuation: continuation
        )
    }

    public var isAvailable: Bool { true }
    public var denialMessage: String? { get async { await engine.currentDenialMessage() } }

    public func start() async {
        await engine.start()
    }

    public func stop() async {
        await engine.stop()
    }

    public func send(_ c: MediaCommand, current: NowPlaying?) async throws {
        try await engine.send(c, current: current)
    }

    public func setStandby(_ standby: Bool) async {
        await engine.setStandby(standby)
    }

    // MARK: Script builders & parser

    public static func appName(for bundleId: String) -> String? {
        switch bundleId {
        case musicBundleId: return "Music"
        case spotifyBundleId: return "Spotify"
        default: return nil
        }
    }

    public static func denialText(forAppName appName: String) -> String {
        "Automation access denied — allow Ledge to control \(appName) in System Settings › Privacy & Security › Automation"
    }

    public static func queryScript(for bundleId: String) -> String? {
        switch bundleId {
        case musicBundleId:
            return """
            tell application "Music"
                set playState to player state as string
                if playState is "stopped" then return "stopped"
                set sep to ASCII character 31
                set tr to current track
                return playState & sep & (name of tr) & sep & (artist of tr) & sep & (album of tr) & sep & (player position as string) & sep & (duration of tr as string) & sep & (shuffle enabled as string) & sep & (song repeat as string)
            end tell
            """
        case spotifyBundleId:
            return """
            tell application "Spotify"
                set playState to player state as string
                if playState is "stopped" then return "stopped"
                set sep to ASCII character 31
                set tr to current track
                return playState & sep & (name of tr) & sep & (artist of tr) & sep & (album of tr) & sep & (player position as string) & sep & (duration of tr as string) & sep & (shuffling as string) & sep & (repeating as string)
            end tell
            """
        default:
            return nil
        }
    }

    public static func commandScript(for bundleId: String, command: MediaCommand) -> String? {
        guard let app = appName(for: bundleId) else { return nil }
        switch command {
        case .toggle:
            return #"tell application "\#(app)" to playpause"#
        case .next:
            return #"tell application "\#(app)" to next track"#
        case .prev:
            return #"tell application "\#(app)" to previous track"#
        case .shuffle:
            if bundleId == musicBundleId {
                return #"tell application "Music" to set shuffle enabled to not shuffle enabled"#
            } else {
                return #"tell application "Spotify" to set shuffling to not shuffling"#
            }
        case .repeat:
            if bundleId == musicBundleId {
                return """
                tell application "Music"
                    if song repeat is off then
                        set song repeat to all
                    else if song repeat is all then
                        set song repeat to one
                    else
                        set song repeat to off
                    end if
                end tell
                """
            } else {
                return #"tell application "Spotify" to set repeating to not repeating"#
            }
        }
    }

    public static func parseOutput(_ raw: String, bundleId: String, now: Date) -> NowPlaying? {
        let trimmed = raw.trimmingCharacters(in: CharacterSet.newlines)
        guard !trimmed.isEmpty, trimmed != "stopped" else { return nil }

        let fields = trimmed.components(separatedBy: fieldSeparator)
        guard fields.count >= 2 else { return nil }

        let stateStr = fields[0].trimmingCharacters(in: .whitespaces).lowercased()
        let state: MediaState
        switch stateStr {
        case "playing", "fast forwarding", "rewinding": state = .playing
        case "paused": state = .paused
        default: return nil
        }

        let title = fields[1]
        guard !title.isEmpty else { return nil }

        let artist: String? = (fields.count > 2 && !fields[2].isEmpty) ? fields[2] : nil
        let album: String? = (fields.count > 3 && !fields[3].isEmpty) ? fields[3] : nil
        let elapsed: Double? = (fields.count > 4) ? parseNumber(fields[4]) : nil
        let rawDuration: Double? = (fields.count > 5) ? parseNumber(fields[5]) : nil
        let duration: Double? = rawDuration.map { bundleId == spotifyBundleId ? $0 / 1000.0 : $0 }

        let shuffle: Bool?
        if fields.count > 6 {
            switch fields[6].trimmingCharacters(in: .whitespaces).lowercased() {
            case "true", "1", "yes": shuffle = true
            case "false", "0", "no": shuffle = false
            default: shuffle = nil
            }
        } else {
            shuffle = nil
        }

        let repeatMode: RepeatMode?
        if fields.count > 7 {
            switch fields[7].trimmingCharacters(in: .whitespaces).lowercased() {
            case "off", "false", "0": repeatMode = .off
            case "all", "true", "1": repeatMode = .all
            case "one": repeatMode = .one
            default: repeatMode = nil
            }
        } else {
            repeatMode = nil
        }

        return NowPlaying(
            source: .appleScript(bundleId: bundleId),
            state: state,
            app: bundleId,
            title: title,
            artist: artist,
            album: album,
            elapsed: elapsed,
            duration: duration,
            shuffle: shuffle,
            repeatMode: repeatMode,
            artwork: nil,
            artworkMime: nil,
            can: nil,
            measuredAt: now
        )
    }

    private static func parseNumber(_ s: String) -> Double? {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        if let v = Double(trimmed) { return v }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }
}

private actor AppleScriptEngine {
    private static let targets = [
        AppleScriptProvider.musicBundleId,
        AppleScriptProvider.spotifyBundleId,
    ]

    private let scripts: AppleScriptRunning
    private let apps: RunningAppChecking
    private let clock: LedgeClock
    private let activations: AsyncStream<Void>
    private let continuation: AsyncStream<NowPlaying?>.Continuation

    private var tasks: [Task<Void, Never>] = []
    private var running = false
    private var standby = false
    private var deniedMessagesByTarget: [String: String] = [:]

    init(
        scripts: AppleScriptRunning,
        apps: RunningAppChecking,
        clock: LedgeClock,
        activations: AsyncStream<Void>,
        continuation: AsyncStream<NowPlaying?>.Continuation
    ) {
        self.scripts = scripts
        self.apps = apps
        self.clock = clock
        self.activations = activations
        self.continuation = continuation
    }

    func currentDenialMessage() -> String? {
        for target in Self.targets {
            if let msg = deniedMessagesByTarget[target] { return msg }
        }
        return nil
    }

    func setStandby(_ value: Bool) {
        standby = value
    }

    func start() async {
        guard !running else { return }
        running = true
        let acts = activations
        let pollTask = Task { [weak self] in
            await self?.pollOnce()
            while !Task.isCancelled {
                do {
                    try await self?.clock.sleep(for: .seconds(1))
                } catch {
                    break
                }
                if Task.isCancelled { break }
                await self?.pollOnce()
            }
        }
        let actTask = Task { [weak self] in
            for await _ in acts {
                if Task.isCancelled { break }
                await self?.clearDenialsAndPoll()
            }
        }
        tasks = [pollTask, actTask]
    }

    func stop() async {
        running = false
        for t in tasks { t.cancel() }
        tasks = []
        continuation.finish()
    }

    func send(_ c: MediaCommand, current: NowPlaying?) async throws {
        let targetBundleId: String
        if case .appleScript(let id) = current?.source {
            targetBundleId = id
        } else if let app = current?.app, Self.targets.contains(app) {
            targetBundleId = app
        } else if let firstRunning = Self.targets.first(where: { apps.isRunning($0) }) {
            targetBundleId = firstRunning
        } else {
            throw LedgeError(code: .unavailable, message: "No active player")
        }

        guard let script = AppleScriptProvider.commandScript(for: targetBundleId, command: c),
              let appName = AppleScriptProvider.appName(for: targetBundleId) else {
            throw LedgeError(code: .unsupported, message: "Unsupported player")
        }

        do {
            _ = try scripts.run(script)
            deniedMessagesByTarget.removeValue(forKey: targetBundleId)
        } catch let err as LedgeError where err.code == .denied {
            let msg = AppleScriptProvider.denialText(forAppName: appName)
            deniedMessagesByTarget[targetBundleId] = msg
            throw LedgeError(code: .denied, message: msg)
        } catch let err as LedgeError {
            throw err
        } catch {
            throw LedgeError(code: .internal, message: "AppleScript command failed")
        }
    }

    private func clearDenialsAndPoll() async {
        deniedMessagesByTarget.removeAll()
        await pollOnce()
    }

    private func pollOnce() async {
        guard running, !standby else { return }
        var candidates: [NowPlaying] = []

        for bundleId in Self.targets {
            guard apps.isRunning(bundleId) else {
                deniedMessagesByTarget.removeValue(forKey: bundleId)
                continue
            }
            if deniedMessagesByTarget[bundleId] != nil {
                continue
            }
            guard let script = AppleScriptProvider.queryScript(for: bundleId),
                  let appName = AppleScriptProvider.appName(for: bundleId) else {
                continue
            }
            do {
                let raw = try scripts.run(script)
                deniedMessagesByTarget.removeValue(forKey: bundleId)
                if let parsed = AppleScriptProvider.parseOutput(raw, bundleId: bundleId, now: clock.now()) {
                    candidates.append(parsed)
                }
            } catch let err as LedgeError where err.code == .denied {
                deniedMessagesByTarget[bundleId] = AppleScriptProvider.denialText(forAppName: appName)
            } catch {
                // Non-denied transient script error (e.g. app closing).
            }
        }

        let chosen = candidates.first(where: { $0.state == .playing }) ?? candidates.first
        continuation.yield(chosen)
    }
}

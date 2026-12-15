import Foundation
import LedgeCore
import LedgeProto

/// Spawns a subprocess and yields newline-delimited stdout lines; terminates the child on stream termination.
public struct ProcessLineStreamer: LineStreaming {
    public init() {}

    public func start(_ exe: String, _ args: [String]) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: exe)
            process.arguments = args
            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = outPipe
            process.standardError = errPipe

            let box = ProcessBox(process: process, outHandle: outPipe.fileHandleForReading, errHandle: errPipe.fileHandleForReading)

            // Drain stderr so the child never blocks on a full pipe buffer.
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                _ = handle.availableData
            }

            continuation.onTermination = { _ in
                box.terminate()
            }

            do {
                try process.run()
            } catch {
                box.cleanupHandles()
                continuation.finish(throwing: CommandError.launchFailed(exe))
                return
            }

            let reader = Task.detached {
                let handle = outPipe.fileHandleForReading
                var buffer = Data()
                let newline = UInt8(ascii: "\n")
                let cr = UInt8(ascii: "\r")

                while !Task.isCancelled {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)

                    while let idx = buffer.firstIndex(of: newline) {
                        var line = buffer[..<idx]
                        if line.last == cr { line = line.dropLast() }
                        if !line.isEmpty {
                            continuation.yield(Data(line))
                        }
                        buffer.removeSubrange(...idx)
                    }
                }

                if !buffer.isEmpty && !Task.isCancelled {
                    var line = buffer[...]
                    if line.last == cr { line = line.dropLast() }
                    if !line.isEmpty {
                        continuation.yield(Data(line))
                    }
                }

                process.waitUntilExit()
                box.cleanupHandles()
                continuation.finish()
            }
            box.setReader(reader)
        }
    }
}

private final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private let outHandle: FileHandle
    private let errHandle: FileHandle
    private var reader: Task<Void, Never>?

    init(process: Process, outHandle: FileHandle, errHandle: FileHandle) {
        self.process = process
        self.outHandle = outHandle
        self.errHandle = errHandle
    }

    func setReader(_ task: Task<Void, Never>) {
        lock.withLock { reader = task }
    }

    func cleanupHandles() {
        errHandle.readabilityHandler = nil
        try? outHandle.close()
        try? errHandle.close()
    }

    func terminate() {
        let task = lock.withLock { () -> Task<Void, Never>? in
            let t = reader
            reader = nil
            return t
        }
        task?.cancel()
        if process.isRunning {
            let pid = process.processIdentifier
            process.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.2) { [process] in
                if process.isRunning && pid > 0 {
                    kill(pid, SIGKILL)
                }
            }
        }
        cleanupHandles()
    }
}

/// Parses `mediaremote-adapter.pl stream` JSON lines, merging `diff:true` payloads onto the last state.
public struct AdapterStreamParser: Sendable {
    private var lastPayload: [String: JSONValue] = [:]

    public init() {}

    public mutating func parse(line: Data, fallbackNow: Date) -> NowPlaying? {
        guard let root = try? JSONDecoder().decode([String: JSONValue].self, from: line) else {
            return nil
        }
        if case .string(let type)? = root["type"], type != "data" {
            return nil
        }

        let isDiff: Bool
        if case .bool(let d)? = root["diff"] {
            isDiff = d
        } else {
            isDiff = false
        }

        let payload: [String: JSONValue]
        if case .object(let obj)? = root["payload"] {
            payload = obj
        } else {
            payload = [:]
        }

        if isDiff {
            for (k, v) in payload {
                if case .null = v {
                    lastPayload.removeValue(forKey: k)
                } else {
                    lastPayload[k] = v
                }
            }
        } else {
            lastPayload = payload
        }

        return Self.decodePayload(lastPayload, fallbackNow: fallbackNow)
    }

    public static func parseGetPayload(_ data: Data, fallbackNow: Date) -> NowPlaying? {
        guard let payload = try? JSONDecoder().decode([String: JSONValue].self, from: data) else {
            return nil
        }
        return decodePayload(payload, fallbackNow: fallbackNow)
    }

    public static func decodePayload(_ payload: [String: JSONValue], fallbackNow: Date) -> NowPlaying? {
        let title = nonEmptyString(payload["title"])
        let playing = boolValue(payload["playing"]) ?? false
        let state: MediaState
        if title == nil {
            state = .stopped
        } else {
            state = playing ? .playing : .paused
        }

        let app = nonEmptyString(payload["bundleIdentifier"])
            ?? nonEmptyString(payload["parentApplicationBundleIdentifier"])
        let artist = nonEmptyString(payload["artist"])
        let album = nonEmptyString(payload["album"])
        let duration = doubleValue(payload["duration"])
        let elapsed = doubleValue(payload["elapsedTime"])
        let measuredAt = nonEmptyString(payload["timestamp"]).flatMap(parseISO8601) ?? fallbackNow

        let shuffle: Bool?
        if let s = intValue(payload["shuffleMode"]) {
            switch s {
            case 1: shuffle = false
            case 2, 3: shuffle = true
            default: shuffle = nil
            }
        } else {
            shuffle = nil
        }

        let repeatMode: RepeatMode?
        if let r = intValue(payload["repeatMode"]) {
            switch r {
            case 1: repeatMode = .off
            case 2: repeatMode = .one
            case 3: repeatMode = .all
            default: repeatMode = nil
            }
        } else {
            repeatMode = nil
        }

        var artworkData: Data?
        var artworkMime: String?
        if let b64 = nonEmptyString(payload["artworkData"]),
           let decoded = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
           !decoded.isEmpty {
            artworkData = decoded
            artworkMime = nonEmptyString(payload["artworkMimeType"]) ?? "image/jpeg"
        }

        let can = parseSupportedCommands(payload["supportedCommands"])

        return NowPlaying(
            source: .adapter,
            state: state,
            app: app,
            title: title,
            artist: artist,
            album: album,
            elapsed: elapsed,
            duration: duration,
            shuffle: shuffle,
            repeatMode: repeatMode,
            artwork: artworkData,
            artworkMime: artworkMime,
            can: can,
            measuredAt: measuredAt
        )
    }

    static func contentItemIdentifier(in line: Data) -> String? {
        guard let root = try? JSONDecoder().decode([String: JSONValue].self, from: line),
              case .object(let payload)? = root["payload"] else { return nil }
        return nonEmptyString(payload["contentItemIdentifier"])
    }

    private static func parseSupportedCommands(_ value: JSONValue?) -> MediaCan? {
        guard case .array(let items)? = value else { return nil }
        var enabledIDs = Set<Int>()
        for item in items {
            guard case .object(let dict) = item,
                  let id = intValue(dict["id"]) else { continue }
            let enabled = boolValue(dict["enabled"]) ?? true
            if enabled { enabledIDs.insert(id) }
        }
        return MediaCan(
            next: enabledIDs.contains(4),
            prev: enabledIDs.contains(5),
            shuffle: enabledIDs.contains(6) || enabledIDs.contains(25),
            repeat: enabledIDs.contains(7) || enabledIDs.contains(26)
        )
    }

    private static func nonEmptyString(_ value: JSONValue?) -> String? {
        guard case .string(let s)? = value else { return nil }
        return s.isEmpty ? nil : s
    }

    private static func boolValue(_ value: JSONValue?) -> Bool? {
        if let b = value?.boolValue { return b }
        if let i = value?.intValue { return i != 0 }
        return nil
    }

    private static func doubleValue(_ value: JSONValue?) -> Double? {
        value?.doubleValue
    }

    private static func intValue(_ value: JSONValue?) -> Int? {
        value?.intValue
    }

    private static func parseISO8601(_ raw: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: raw) { return d }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }
}

/// Reads system now-playing state from the vendored `ungive/mediaremote-adapter` Perl shim.
public final class AdapterProvider: NowPlayingProviding, @unchecked Sendable {
    private let engine: AdapterEngine
    public let updates: AsyncStream<NowPlaying?>

    public convenience init() {
        self.init(
            adapterDir: Self.defaultAdapterDir(),
            streamer: ProcessLineStreamer(),
            runner: ProcessCommandRunner(),
            clock: SystemClock()
        )
    }

    /// `recheckDelays`: how long to wait between asking again while nothing is playing.
    public init(
        adapterDir: URL?, streamer: LineStreaming, runner: CommandRunning, clock: LedgeClock,
        recheckDelays: [Double] = [1, 2, 4, 8, 16]
    ) {
        let (stream, continuation) = AsyncStream<NowPlaying?>.makeStream(bufferingPolicy: .bufferingNewest(16))
        self.updates = stream
        self.engine = AdapterEngine(
            adapterDir: adapterDir,
            streamer: streamer,
            runner: runner,
            clock: clock,
            recheckDelays: recheckDelays,
            continuation: continuation
        )
    }

    public var isAvailable: Bool { engine.isAvailableSync }

    public func start() async {
        await engine.start()
    }

    public func stop() async {
        await engine.stop()
    }

    public func send(_ c: MediaCommand, current: NowPlaying?) async throws {
        try await engine.send(c, current: current)
    }

    public static func defaultAdapterDir() -> URL? {
        var candidates: [URL] = []
        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent("mediaremote-adapter", isDirectory: true))
        }
        if let envPath = ProcessInfo.processInfo.environment["LEDGE_MEDIA_ADAPTER_DIR"], !envPath.isEmpty {
            candidates.append(URL(fileURLWithPath: envPath, isDirectory: true))
        }
        let repoFromFile = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("vendor/mediaremote-adapter", isDirectory: true)
        candidates.append(repoFromFile)
        let cwdRepo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("vendor/mediaremote-adapter", isDirectory: true)
        candidates.append(cwdRepo)

        let fm = FileManager.default
        for dir in candidates {
            let script = dir.appendingPathComponent("mediaremote-adapter.pl").path
            let framework = dir.appendingPathComponent("MediaRemoteAdapter.framework").path
            if fm.fileExists(atPath: script) && fm.fileExists(atPath: framework) {
                return dir
            }
        }
        return nil
    }
}

private actor AdapterEngine {
    private struct TrackIdentity: Equatable {
        let app: String?
        let title: String?
        let artist: String?
        let album: String?
        let contentId: String?
    }

    private let adapterDir: URL?
    private let streamer: LineStreaming
    private let runner: CommandRunning
    private let clock: LedgeClock
    private let continuation: AsyncStream<NowPlaying?>.Continuation
    private let availableFlag: AtomicFlag

    private var loopTask: Task<Void, Never>?
    private var running = false
    private var cachedArtworkKey: TrackIdentity?
    private var cachedArtwork: Data?
    private var cachedArtworkMime: String?
    private var latestItem: NowPlaying?
    private var artworkRetry: Task<Void, Never>?
    private var recheckTask: Task<Void, Never>?
    private let recheckDelays: [Double]
    /// Waits between further tries after a new song arrives without artwork.
    private static let artworkRetryDelays: [Double] = [0.5, 1, 2, 4]

    init(
        adapterDir: URL?,
        streamer: LineStreaming,
        runner: CommandRunning,
        clock: LedgeClock,
        recheckDelays: [Double],
        continuation: AsyncStream<NowPlaying?>.Continuation
    ) {
        self.recheckDelays = recheckDelays
        self.adapterDir = adapterDir
        self.streamer = streamer
        self.runner = runner
        self.clock = clock
        self.continuation = continuation
        self.availableFlag = AtomicFlag(adapterDir != nil)
    }

    nonisolated var isAvailableSync: Bool { availableFlag.get() }

    func start() async {
        guard !running else { return }
        running = true
        guard let dir = adapterDir else {
            availableFlag.set(false)
            continuation.yield(nil)
            return
        }
        loopTask = Task { [weak self] in
            await self?.runLoop(dir: dir)
        }
    }

    func stop() async {
        running = false
        loopTask?.cancel()
        loopTask = nil
        artworkRetry?.cancel()
        artworkRetry = nil
        recheckTask?.cancel()
        recheckTask = nil
        continuation.finish()
    }

    func send(_ c: MediaCommand, current: NowPlaying?) async throws {
        guard let dir = adapterDir, availableFlag.get() else {
            throw LedgeError(code: .unavailable, message: "MediaRemote adapter is unavailable")
        }
        let scriptPath = dir.appendingPathComponent("mediaremote-adapter.pl").path
        let frameworkPath = dir.appendingPathComponent("MediaRemoteAdapter.framework").path

        let subArgs: [String]
        switch c {
        case .toggle:
            subArgs = ["send", "2"]
        case .next:
            subArgs = ["send", "4"]
        case .prev:
            subArgs = ["send", "5"]
        case .shuffle:
            let nextMode = (current?.shuffle == true) ? "1" : "3"
            subArgs = ["shuffle", nextMode]
        case .repeat:
            let nextMode: String
            switch current?.repeatMode {
            case nil, .off: nextMode = "3"
            case .all: nextMode = "2"
            case .one: nextMode = "1"
            }
            subArgs = ["repeat", nextMode]
        }

        let result: CommandResult
        do {
            result = try await runner.run("/usr/bin/perl", [scriptPath, frameworkPath] + subArgs, timeout: 5)
        } catch CommandError.timedOut {
            throw LedgeError(code: .unavailable, message: "Media command timed out")
        } catch {
            throw LedgeError(code: .internal, message: "Could not send media command")
        }

        if result.status != 0 {
            let stderr = String(data: result.stderr, encoding: .utf8) ?? ""
            let firstLine = stderr.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
            if firstLine.localizedCaseInsensitiveContains("not supported") {
                throw LedgeError(code: .unsupported, message: firstLine)
            }
            throw LedgeError(code: .internal, message: firstLine.isEmpty ? "Media command failed" : firstLine)
        }
    }

    private func runLoop(dir: URL) async {
        let scriptPath = dir.appendingPathComponent("mediaremote-adapter.pl").path
        let frameworkPath = dir.appendingPathComponent("MediaRemoteAdapter.framework").path
        let testClientPath = dir.appendingPathComponent("MediaRemoteAdapterTestClient").path

        // Probe MediaRemote entitlement; while it fails, AppleScript serves. The probe can fail once and
        // pass a moment later, so ask a few more times. Not forever: each probe briefly registers a fake
        // player with macOS.
        var probeBackoff = Backoff()
        var retriesLeft = 5
        while true {
            let result = try? await runner.run(
                "/usr/bin/perl",
                [scriptPath, frameworkPath, testClientPath, "test"],
                timeout: 10
            )
            if Task.isCancelled || !running { return }
            if result?.status == 0 { break }
            availableFlag.set(false)
            continuation.yield(nil)
            if retriesLeft == 0 { return }
            retriesLeft -= 1
            do {
                try await clock.sleep(for: .seconds(probeBackoff.next()))
            } catch {
                return
            }
        }
        availableFlag.set(true)

        var backoff = Backoff()
        let streamArgs = [scriptPath, frameworkPath, "stream", "--no-artwork", "--no-diff"]

        while running && !Task.isCancelled {
            var parser = AdapterStreamParser()
            let stream = streamer.start("/usr/bin/perl", streamArgs)
            recheckWhileNothingPlays(scriptPath: scriptPath, frameworkPath: frameworkPath)
            do {
                for try await line in stream {
                    if Task.isCancelled || !running { break }
                    guard var item = parser.parse(line: line, fallbackNow: clock.now()) else {
                        continue
                    }
                    backoff.reset()
                    if item.title == nil {
                        recheckWhileNothingPlays(scriptPath: scriptPath, frameworkPath: frameworkPath)
                    } else {
                        recheckTask?.cancel()
                    }
                    item = await enrichArtwork(item, rawLine: line, scriptPath: scriptPath, frameworkPath: frameworkPath)
                    latestItem = item
                    continuation.yield(item)
                }
            } catch {
                // Stream failed; fall through to backoff restart unless cancelled.
            }
            recheckTask?.cancel()

            if Task.isCancelled || !running { break }
            let delay = backoff.next()
            do {
                try await clock.sleep(for: .seconds(delay))
            } catch {
                break
            }
        }
    }

    /// The stream reports changes, and can open with nothing while a player is already mid-song. `get` asks
    /// for the current state, a few times only, so an idle Mac is not polled.
    private func recheckWhileNothingPlays(scriptPath: String, frameworkPath: String) {
        recheckTask?.cancel()
        recheckTask = Task { [weak self] in
            await self?.recheck(scriptPath: scriptPath, frameworkPath: frameworkPath)
        }
    }

    private func recheck(scriptPath: String, frameworkPath: String) async {
        for delay in recheckDelays {
            do { try await clock.sleep(for: .seconds(delay)) } catch { return }
            guard running, !Task.isCancelled else { return }
            guard let res = try? await runner.run("/usr/bin/perl", [scriptPath, frameworkPath, "get"], timeout: 5),
                  res.status == 0,
                  let item = AdapterStreamParser.parseGetPayload(res.stdout, fallbackNow: clock.now()),
                  item.title != nil else { continue }
            guard running, !Task.isCancelled else { return }   // the stream may have spoken while we asked
            latestItem = item
            continuation.yield(item)
            return
        }
    }

    private func enrichArtwork(
        _ item: NowPlaying,
        rawLine: Data,
        scriptPath: String,
        frameworkPath: String
    ) async -> NowPlaying {
        guard let title = item.title, !title.isEmpty else {
            artworkRetry?.cancel()
            cachedArtworkKey = nil
            cachedArtwork = nil
            cachedArtworkMime = nil
            return item
        }

        let key = TrackIdentity(
            app: item.app,
            title: title,
            artist: item.artist,
            album: item.album,
            contentId: AdapterStreamParser.contentItemIdentifier(in: rawLine)
        )

        var enriched = item
        if let bytes = item.artwork, !bytes.isEmpty {
            cachedArtworkKey = key
            cachedArtwork = bytes
            cachedArtworkMime = item.artworkMime
            return enriched
        }

        if cachedArtworkKey == key {
            enriched.artwork = cachedArtwork
            enriched.artworkMime = cachedArtworkMime
            return enriched
        }

        // New track without inline artwork: fetch it with `get`. Players often publish the new title a
        // moment before its artwork, so a miss is tried again in the background.
        artworkRetry?.cancel()
        cachedArtworkKey = key
        cachedArtwork = nil
        cachedArtworkMime = nil

        if let art = await fetchArtwork(title: title, scriptPath: scriptPath, frameworkPath: frameworkPath) {
            cachedArtwork = art.bytes
            cachedArtworkMime = art.mime
            enriched.artwork = art.bytes
            enriched.artworkMime = art.mime
        } else {
            artworkRetry = Task { [weak self] in
                await self?.retryArtwork(for: key, title: title, scriptPath: scriptPath, frameworkPath: frameworkPath)
            }
        }
        return enriched
    }

    private func fetchArtwork(title: String, scriptPath: String, frameworkPath: String) async -> (bytes: Data, mime: String?)? {
        guard let res = try? await runner.run("/usr/bin/perl", [scriptPath, frameworkPath, "get"], timeout: 5),
              res.status == 0,
              !res.stdout.isEmpty,
              let fetched = AdapterStreamParser.parseGetPayload(res.stdout, fallbackNow: clock.now()),
              fetched.title == title,   // the song may have changed while we asked
              let bytes = fetched.artwork,
              !bytes.isEmpty else { return nil }
        return (bytes, fetched.artworkMime)
    }

    private func retryArtwork(for key: TrackIdentity, title: String, scriptPath: String, frameworkPath: String) async {
        for delay in Self.artworkRetryDelays {
            do { try await clock.sleep(for: .seconds(delay)) } catch { return }
            guard running, cachedArtworkKey == key else { return }
            guard let art = await fetchArtwork(title: title, scriptPath: scriptPath, frameworkPath: frameworkPath) else { continue }
            guard !Task.isCancelled, running, cachedArtworkKey == key, var item = latestItem else { return }
            cachedArtwork = art.bytes
            cachedArtworkMime = art.mime
            item.artwork = art.bytes
            item.artworkMime = art.mime
            latestItem = item
            continuation.yield(item)
            return
        }
    }
}

private final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool
    init(_ value: Bool) { self.value = value }
    func get() -> Bool { lock.withLock { value } }
    func set(_ newValue: Bool) { lock.withLock { value = newValue } }
}

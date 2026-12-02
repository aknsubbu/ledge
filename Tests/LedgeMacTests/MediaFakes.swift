import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeMac

/// Scripted line stream double for `AdapterProvider`. Each `start` call pops the next scripted stream
/// (or finishes immediately once the script queue is exhausted) and records the invocation.
final class MediaLineStreamFake: LineStreaming, @unchecked Sendable {
    struct Call: Sendable, Equatable {
        let exe: String
        let args: [String]
    }

    private let lock = NSLock()
    private var _calls: [Call] = []
    private var _scripts: [(AsyncStream<Data>, AsyncStream<Data>.Continuation)] = []
    private var _nextIndex = 0

    init() {}

    var calls: [Call] { lock.withLock { _calls } }
    var startCount: Int { lock.withLock { _calls.count } }

    /// Enqueues a controllable stream for the next `start` call. Returns its continuation to yield lines or finish.
    @discardableResult
    func enqueueStream() -> AsyncStream<Data>.Continuation {
        let (stream, cont) = AsyncStream<Data>.makeStream()
        lock.withLock { _scripts.append((stream, cont)) }
        return cont
    }

    /// Enqueues a stream that immediately emits `lines` and finishes.
    func enqueueImmediate(lines: [Data]) {
        let cont = enqueueStream()
        for line in lines { cont.yield(line) }
        cont.finish()
    }

    func start(_ exe: String, _ args: [String]) -> AsyncThrowingStream<Data, Error> {
        let scripted: AsyncStream<Data>? = lock.withLock {
            _calls.append(Call(exe: exe, args: args))
            guard _nextIndex < _scripts.count else { return nil }
            let pair = _scripts[_nextIndex]
            _nextIndex += 1
            return pair.0
        }
        return AsyncThrowingStream { continuation in
            guard let scripted else {
                continuation.finish()
                return
            }
            let forward = Task {
                for await line in scripted {
                    if Task.isCancelled { break }
                    continuation.yield(line)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                forward.cancel()
            }
        }
    }
}

/// In-memory AppleScript double. Never invokes `NSAppleScript` or real Music/Spotify.
final class MediaAppleScriptFake: AppleScriptRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []
    private var handler: @Sendable (String) throws -> String

    init(_ handler: @escaping @Sendable (String) throws -> String = { _ in "stopped" }) {
        self.handler = handler
    }

    var calls: [String] { lock.withLock { _calls } }

    func setHandler(_ handler: @escaping @Sendable (String) throws -> String) {
        lock.withLock { self.handler = handler }
    }

    func run(_ source: String) throws -> String {
        let h = lock.withLock { () -> (@Sendable (String) throws -> String) in
            _calls.append(source)
            return handler
        }
        return try h(source)
    }
}

/// In-memory running-app double.
final class MediaRunningAppFake: RunningAppChecking, @unchecked Sendable {
    private let lock = NSLock()
    private var running: Set<String>

    init(running: Set<String> = []) {
        self.running = running
    }

    func setRunning(_ bundleId: String, _ isRunning: Bool) {
        lock.withLock {
            if isRunning { running.insert(bundleId) } else { running.remove(bundleId) }
        }
    }

    func isRunning(_ bundleId: String) -> Bool {
        lock.withLock { running.contains(bundleId) }
    }
}

/// Fake `NowPlayingProviding` for `MediaServiceTests`.
final class MediaProviderFake: NowPlayingProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _isAvailable: Bool
    private var _denialMessage: String?
    private var _sentCommands: [(cmd: MediaCommand, current: NowPlaying?)] = []
    private let continuation: AsyncStream<NowPlaying?>.Continuation
    let updates: AsyncStream<NowPlaying?>

    init(isAvailable: Bool = true) {
        self._isAvailable = isAvailable
        (self.updates, self.continuation) = AsyncStream<NowPlaying?>.makeStream()
    }

    var isAvailable: Bool {
        get { lock.withLock { _isAvailable } }
        set { lock.withLock { _isAvailable = newValue } }
    }

    var denialMessage: String? {
        get { lock.withLock { _denialMessage } }
        set { lock.withLock { _denialMessage = newValue } }
    }

    var sentCommands: [(cmd: MediaCommand, current: NowPlaying?)] {
        lock.withLock { _sentCommands }
    }

    func emit(_ value: NowPlaying?) {
        continuation.yield(value)
    }

    func send(_ c: MediaCommand, current: NowPlaying?) async throws {
        lock.withLock { _sentCommands.append((c, current)) }
    }

    func stop() async {
        continuation.finish()
    }
}

struct MediaHarness {
    let service: MediaService
    let clock: ManualClock
    let hub: Hub

    init(providers: [NowPlayingProviding]) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-media-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        hub = Hub(paths: Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot")))
        clock = ManualClock()
        service = MediaService(providers: providers, clock: clock)
    }

    func start() async {
        await hub.setServices([service])
        await service.start(hub: hub)
    }

    func slice(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status != .loading }) async -> AnySliceEnvelope? {
        await macWaitSlice(hub, "media", predicate)
    }

    func media(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status == .ok }) async -> MediaSlice? {
        await slice(predicate)?.decoded(MediaSlice.self)
    }

    func call(_ action: String, _ json: String = "{}") async throws -> Data? {
        try await service.handle(action: action, params: Data(json.utf8))
    }
}

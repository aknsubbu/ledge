import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeMac

struct DictationTestError: Error, LocalizedError {
    var errorDescription: String?
    init(_ message: String) { self.errorDescription = message }
}

/// Scriptable SpeechTranscribing double. Never accesses Microphone or Speech frameworks.
final class DictationTranscriberFake: SpeechTranscribing, @unchecked Sendable {
    private let lock = NSLock()
    private var _auth: SpeechAuth = .granted
    private var _onDeviceAvailable = true
    private var _startCount = 0
    private var _stopCount = 0
    private var _stopText: String?
    private var _latestPartial = ""
    private var _startError: Error?
    private var _streamCont: AsyncThrowingStream<String, Error>.Continuation?

    var auth: SpeechAuth {
        get { lock.withLock { _auth } }
        set { lock.withLock { _auth = newValue } }
    }
    var onDeviceAvailable: Bool {
        get { lock.withLock { _onDeviceAvailable } }
        set { lock.withLock { _onDeviceAvailable = newValue } }
    }
    var stopText: String? {
        get { lock.withLock { _stopText } }
        set { lock.withLock { _stopText = newValue } }
    }
    var startError: Error? {
        get { lock.withLock { _startError } }
        set { lock.withLock { _startError = newValue } }
    }
    var startCount: Int { lock.withLock { _startCount } }
    var stopCount: Int { lock.withLock { _stopCount } }

    func authorization() async -> SpeechAuth { auth }

    func isOnDeviceAvailable() async -> Bool { onDeviceAvailable }

    func start() async throws -> AsyncThrowingStream<String, Error> {
        try lock.withLock {
            if let err = _startError { throw err }
            _startCount += 1
            _latestPartial = ""
            let (stream, cont) = AsyncThrowingStream<String, Error>.makeStream()
            _streamCont = cont
            return stream
        }
    }

    func emit(_ partial: String) {
        let cont = lock.withLock { () -> AsyncThrowingStream<String, Error>.Continuation? in
            _latestPartial = partial
            return _streamCont
        }
        cont?.yield(partial)
    }

    func failStream(_ error: Error) {
        let cont = lock.withLock { () -> AsyncThrowingStream<String, Error>.Continuation? in
            let c = _streamCont
            _streamCont = nil
            return c
        }
        cont?.finish(throwing: error)
    }

    func finishStream() {
        let cont = lock.withLock { () -> AsyncThrowingStream<String, Error>.Continuation? in
            let c = _streamCont
            _streamCont = nil
            return c
        }
        cont?.finish()
    }

    func stop() async -> String {
        let (cont, text) = lock.withLock { () -> (AsyncThrowingStream<String, Error>.Continuation?, String) in
            _stopCount += 1
            let c = _streamCont
            _streamCont = nil
            let text = _stopText ?? _latestPartial
            return (c, text)
        }
        cont?.finish()
        return text
    }
}

struct DictationHarness {
    let service: DictationService
    let transcriber: DictationTranscriberFake
    let clock: ManualClock
    let hub: Hub

    init() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ledge-dictation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        hub = Hub(paths: Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot")))
        clock = ManualClock()
        transcriber = DictationTranscriberFake()
        service = DictationService(transcriber: transcriber, clock: clock)
    }

    func startService() async {
        await hub.setServices([service])
        await service.start(hub: hub)
    }

    func call(_ action: String, _ json: String = "{}") async throws -> Data? {
        try await service.handle(action: action, params: Data(json.utf8))
    }

    func decodeStop(_ data: Data?) throws -> DictateStopResult {
        let raw = data ?? Data()
        return try JSONDecoder().decode(DictateStopResult.self, from: raw)
    }

    func waitForSleepers(_ n: Int = 1) async {
        let deadline = Date().addingTimeInterval(3)
        while clock.sleeperCount < n && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    func waitUntil(timeout: TimeInterval = 3, _ condition: @Sendable () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await condition()
    }
}

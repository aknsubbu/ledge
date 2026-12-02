import Foundation
import LedgeCore
import LedgeProto

/// On-device dictation service handling `dictate.start` and `dictate.stop` (P2).
/// Publishes no slice; clients receive the final trimmed transcript from `dictate.stop`.
public final class DictationService: LedgeService {
    public static let maxSeconds: TimeInterval = 60
    public let name = "dictation"
    private let engine: DictationEngine

    public convenience init() {
        if #available(macOS 26, *) {
            self.init(transcriber: SpeechAnalyzerTranscriber(), clock: SystemClock())
        } else {
            self.init(transcriber: SFSpeechTranscriber(), clock: SystemClock())
        }
    }

    public init(transcriber: SpeechTranscribing, clock: LedgeClock) {
        self.engine = DictationEngine(transcriber: transcriber, clock: clock)
    }

    public func start(hub: Hub) async {}

    public func stop() async {
        await engine.shutdown()
    }

    public func handle(action: String, params: Data) async throws -> Data? {
        try await engine.handle(action: action, params: params)
    }

    internal var latestPartialForTesting: String {
        get async { await engine.latestPartial }
    }

    internal var isFailedForTesting: Bool {
        get async { await engine.isFailed }
    }
}

private actor DictationEngine {
    private enum State {
        case idle
        case starting
        case listening(latest: String, streamTask: Task<Void, Never>, timerTask: Task<Void, Never>)
        case finished(text: String)
        case failed(message: String)
    }

    private let transcriber: SpeechTranscribing
    private let clock: LedgeClock
    private var state: State = .idle
    private var sessionID: UInt64 = 0

    init(transcriber: SpeechTranscribing, clock: LedgeClock) {
        self.transcriber = transcriber
        self.clock = clock
    }

    var latestPartial: String {
        switch state {
        case .listening(let latest, _, _): return latest
        case .finished(let text): return text
        case .idle, .starting, .failed: return ""
        }
    }

    var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    func shutdown() async {
        sessionID &+= 1
        switch state {
        case .listening(_, let streamTask, let timerTask):
            streamTask.cancel()
            timerTask.cancel()
            state = .idle
            _ = await transcriber.stop()
        case .starting, .finished, .failed, .idle:
            state = .idle
        }
    }

    func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "dictate.start":
            try await handleStart()
            return Data("{}".utf8)
        case "dictate.stop":
            let result = try await handleStop()
            return try JSONEncoder().encode(result)
        default:
            return nil
        }
    }

    private func handleStart() async throws {
        switch state {
        case .listening, .starting:
            throw LedgeError(code: .invalidState, message: "Dictation already in progress")
        case .idle, .finished, .failed:
            break
        }

        state = .starting
        sessionID &+= 1
        let currentSession = sessionID
        var started = false
        defer {
            if !started, case .starting = state, sessionID == currentSession {
                state = .idle
            }
        }

        switch await transcriber.authorization() {
        case .granted:
            break
        case .notDetermined:
            throw LedgeError(code: .unavailable, message: "Grant Microphone and Speech access")
        case .deniedMicrophone:
            throw LedgeError(
                code: .denied,
                message: "Microphone access denied — enable Ledge in System Settings › Privacy & Security › Microphone"
            )
        case .deniedSpeech:
            throw LedgeError(
                code: .denied,
                message: "Speech Recognition access denied — enable Ledge in System Settings › Privacy & Security › Speech Recognition"
            )
        }

        guard await transcriber.isOnDeviceAvailable() else {
            throw LedgeError(code: .unavailable, message: "On-device dictation is unavailable for this language")
        }

        let stream: AsyncThrowingStream<String, Error>
        do {
            stream = try await transcriber.start()
        } catch let e as LedgeError {
            throw e
        } catch {
            throw LedgeError(code: .internal, message: "Could not start dictation")
        }

        // If shutdown() ran while awaiting transcriber calls, stop immediately.
        guard case .starting = state, sessionID == currentSession else {
            _ = await transcriber.stop()
            throw LedgeError(code: .invalidState, message: "Dictation stopped")
        }

        let streamTask = Task { [weak self] in
            guard let self else { return }
            await self.consumeStream(stream, session: currentSession)
        }
        let timerTask = Task { [weak self] in
            guard let self else { return }
            await self.runAutoStopTimer(session: currentSession)
        }

        state = .listening(latest: "", streamTask: streamTask, timerTask: timerTask)
        started = true
    }

    private func handleStop() async throws -> DictateStopResult {
        switch state {
        case .idle, .starting:
            throw LedgeError(code: .invalidState, message: "Dictation is not active")
        case .finished(let text):
            state = .idle
            return DictateStopResult(text: text)
        case .failed(let message):
            state = .idle
            throw LedgeError(code: .internal, message: message)
        case .listening(let latest, let streamTask, let timerTask):
            sessionID &+= 1
            streamTask.cancel()
            timerTask.cancel()
            state = .idle
            let finalText = await transcriber.stop()
            let chosen = finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? latest : finalText
            return DictateStopResult(text: chosen.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func consumeStream(_ stream: AsyncThrowingStream<String, Error>, session: UInt64) async {
        do {
            for try await partial in stream {
                guard case .listening(_, let st, let tt) = state, sessionID == session else { return }
                state = .listening(latest: partial, streamTask: st, timerTask: tt)
            }
        } catch {
            guard !Task.isCancelled, case .listening(_, _, let timerTask) = state, sessionID == session else { return }
            timerTask.cancel()
            let message: String
            if let e = error as? LedgeError {
                message = e.message
            } else {
                let desc = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                message = desc.isEmpty ? "Dictation failed" : desc
            }
            state = .failed(message: message)
            _ = await transcriber.stop()
        }
    }

    private func runAutoStopTimer(session: UInt64) async {
        do {
            try await clock.sleep(for: .seconds(DictationService.maxSeconds))
        } catch {
            return
        }
        guard !Task.isCancelled, case .listening(let latest, let streamTask, _) = state, sessionID == session else {
            return
        }
        sessionID &+= 1
        streamTask.cancel()
        let finalText = await transcriber.stop()
        let chosen = finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? latest : finalText
        state = .finished(text: chosen.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

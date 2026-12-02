@preconcurrency import AVFoundation
import Foundation
import LedgeCore
@preconcurrency import Speech

public enum SpeechAuth: Sendable, Equatable {
    case granted
    case notDetermined
    case deniedMicrophone
    case deniedSpeech
}

public protocol SpeechTranscribing: Sendable {
    func authorization() async -> SpeechAuth
    /// Checks on-device model availability without triggering a download or using cloud recognition.
    func isOnDeviceAvailable() async -> Bool
    func start() async throws -> AsyncThrowingStream<String, Error>
    func stop() async -> String
}

enum SpeechAuthorizationCheck {
    static func current() -> SpeechAuth {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        if mic == .denied || mic == .restricted {
            return .deniedMicrophone
        }
        let speech = SFSpeechRecognizer.authorizationStatus()
        if speech == .denied || speech == .restricted {
            return .deniedSpeech
        }
        if mic == .notDetermined || speech == .notDetermined {
            return .notDetermined
        }
        return .granted
    }
}

/// On-device Speech framework transcriber for macOS 26+ using `SpeechAnalyzer` and `SpeechTranscriber`.
@available(macOS 26, *)
public final class SpeechAnalyzerTranscriber: SpeechTranscribing, @unchecked Sendable {
    private let locale: Locale
    private let lock = NSLock()

    private var audioEngine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var streamContinuation: AsyncThrowingStream<String, Error>.Continuation?
    private var latestText = ""
    private var stopping = false

    public init(locale: Locale = .current) {
        self.locale = locale
    }

    public func authorization() async -> SpeechAuth {
        SpeechAuthorizationCheck.current()
    }

    public func isOnDeviceAvailable() async -> Bool {
        guard SpeechTranscriber.isAvailable else { return false }
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            return false
        }
        let installed = await SpeechTranscriber.installedLocales
        if installed.contains(where: { $0.identifier == supported.identifier }) {
            return true
        }
        let module = SpeechTranscriber(locale: supported, preset: .progressiveTranscription)
        return await AssetInventory.status(forModules: [module]) == .installed
    }

    public func start() async throws -> AsyncThrowingStream<String, Error> {
        guard SpeechTranscriber.isAvailable,
              let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
              await isOnDeviceAvailable() else {
            throw LedgeError(code: .unavailable, message: "On-device dictation is unavailable for this language")
        }

        let module = SpeechTranscriber(locale: supported, preset: .progressiveTranscription)
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let naturalFormat = inputNode.outputFormat(forBus: 0)
        let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [module],
            considering: naturalFormat
        ) ?? naturalFormat

        let converter: AVAudioConverter? = (analyzerFormat != naturalFormat)
            ? AVAudioConverter(from: naturalFormat, to: analyzerFormat)
            : nil

        let (inputStream, inputCont) = AsyncStream<AnalyzerInput>.makeStream()
        let (outputStream, outputCont) = AsyncThrowingStream<String, Error>.makeStream()

        let speechAnalyzer = SpeechAnalyzer(modules: [module])
        try await speechAnalyzer.prepareToAnalyze(in: analyzerFormat)

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: naturalFormat) { buffer, _ in
            if let converter {
                let ratio = analyzerFormat.sampleRate / naturalFormat.sampleRate
                let frameCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1
                guard let converted = AVAudioPCMBuffer(pcmFormat: analyzerFormat, frameCapacity: frameCapacity) else {
                    return
                }
                var error: NSError?
                var consumed = false
                converter.convert(to: converted, error: &error) { _, outStatus in
                    if consumed {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    consumed = true
                    outStatus.pointee = .haveData
                    return buffer
                }
                if error == nil && converted.frameLength > 0 {
                    inputCont.yield(AnalyzerInput(buffer: converted))
                }
            } else {
                inputCont.yield(AnalyzerInput(buffer: buffer))
            }
        }

        do {
            engine.prepare()
            try engine.start()
            try await speechAnalyzer.start(inputSequence: inputStream)
        } catch {
            inputNode.removeTap(onBus: 0)
            engine.stop()
            inputCont.finish()
            outputCont.finish()
            throw LedgeError(code: .internal, message: "Could not start audio capture")
        }

        let rTask = Task { [weak self] in
            var finalized = ""
            do {
                for try await result in module.results {
                    let segment = String(result.text.characters)
                    let cumulative: String
                    if result.isFinal {
                        finalized += segment
                        cumulative = finalized
                    } else {
                        cumulative = finalized + segment
                    }
                    self?.setLatestText(cumulative)
                    outputCont.yield(cumulative)
                }
                outputCont.finish()
            } catch {
                let wasStopping = self?.isStopping ?? false
                if wasStopping {
                    outputCont.finish()
                } else {
                    outputCont.finish(throwing: error)
                }
            }
        }

        lock.withLock {
            self.audioEngine = engine
            self.analyzer = speechAnalyzer
            self.inputContinuation = inputCont
            self.resultsTask = rTask
            self.streamContinuation = outputCont
            self.latestText = ""
            self.stopping = false
        }

        return outputStream
    }

    public func stop() async -> String {
        let (engine, speechAnalyzer, inputCont, rTask, outCont) = lock.withLock {
            () -> (
                AVAudioEngine?,
                SpeechAnalyzer?,
                AsyncStream<AnalyzerInput>.Continuation?,
                Task<Void, Never>?,
                AsyncThrowingStream<String, Error>.Continuation?
            ) in
            stopping = true
            let e = audioEngine
            let a = analyzer
            let ic = inputContinuation
            let rt = resultsTask
            let oc = streamContinuation
            audioEngine = nil
            analyzer = nil
            inputContinuation = nil
            resultsTask = nil
            streamContinuation = nil
            return (e, a, ic, rt, oc)
        }

        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        inputCont?.finish()
        if let speechAnalyzer {
            try? await speechAnalyzer.finalizeAndFinishThroughEndOfInput()
        }
        if let rTask {
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await rTask.value }
                group.addTask {
                    try? await Task.sleep(for: .seconds(1))
                    rTask.cancel()
                }
                _ = await group.next()
                group.cancelAll()
            }
        }
        outCont?.finish()
        return lock.withLock { latestText }
    }

    private var isStopping: Bool { lock.withLock { stopping } }

    private func setLatestText(_ text: String) {
        lock.withLock { latestText = text }
    }
}

/// On-device `SFSpeechRecognizer` transcriber (`requiresOnDeviceRecognition = true`) for macOS 15.
public final class SFSpeechTranscriber: SpeechTranscribing, @unchecked Sendable {
    private let locale: Locale
    private let lock = NSLock()

    private var audioEngine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var streamContinuation: AsyncThrowingStream<String, Error>.Continuation?
    private var finalWaiter: CheckedContinuation<String, Never>?
    private var latestText = ""
    private var stopping = false

    public init(locale: Locale = .current) {
        self.locale = locale
    }

    public func authorization() async -> SpeechAuth {
        SpeechAuthorizationCheck.current()
    }

    public func isOnDeviceAvailable() async -> Bool {
        guard let recognizer = SFSpeechRecognizer(locale: locale) else { return false }
        return recognizer.supportsOnDeviceRecognition
    }

    public func start() async throws -> AsyncThrowingStream<String, Error> {
        guard let recognizer = SFSpeechRecognizer(locale: locale),
              recognizer.supportsOnDeviceRecognition,
              recognizer.isAvailable else {
            throw LedgeError(code: .unavailable, message: "On-device dictation is unavailable for this language")
        }

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)

        let (stream, cont) = AsyncThrowingStream<String, Error>.makeStream()

        lock.withLock {
            self.audioEngine = engine
            self.request = req
            self.streamContinuation = cont
            self.latestText = ""
            self.stopping = false
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            req.append(buffer)
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            engine.stop()
            lock.withLock {
                self.audioEngine = nil
                self.request = nil
                self.streamContinuation = nil
            }
            cont.finish()
            throw LedgeError(code: .internal, message: "Could not start audio capture")
        }

        let task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let text = result.bestTranscription.formattedString
                let (c, waiter) = self.lock.withLock { () -> (AsyncThrowingStream<String, Error>.Continuation?, CheckedContinuation<String, Never>?) in
                    self.latestText = text
                    if result.isFinal {
                        let w = self.finalWaiter
                        self.finalWaiter = nil
                        return (self.streamContinuation, w)
                    }
                    return (self.streamContinuation, nil)
                }
                c?.yield(text)
                if result.isFinal {
                    c?.finish()
                    waiter?.resume(returning: text)
                }
            }
            if let error {
                let (c, waiter, wasStopping, text) = self.lock.withLock {
                    () -> (AsyncThrowingStream<String, Error>.Continuation?, CheckedContinuation<String, Never>?, Bool, String) in
                    let c = self.streamContinuation
                    self.streamContinuation = nil
                    let w = self.finalWaiter
                    self.finalWaiter = nil
                    return (c, w, self.stopping, self.latestText)
                }
                if wasStopping {
                    c?.finish()
                } else {
                    c?.finish(throwing: error)
                }
                waiter?.resume(returning: text)
            }
        }

        lock.withLock {
            self.recognitionTask = task
        }

        return stream
    }

    public func stop() async -> String {
        let (engine, req, task, cont) = lock.withLock {
            () -> (AVAudioEngine?, SFSpeechAudioBufferRecognitionRequest?, SFSpeechRecognitionTask?, AsyncThrowingStream<String, Error>.Continuation?) in
            stopping = true
            let e = audioEngine
            let r = request
            let t = recognitionTask
            let c = streamContinuation
            audioEngine = nil
            request = nil
            recognitionTask = nil
            streamContinuation = nil
            return (e, r, t, c)
        }

        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        req?.endAudio()
        task?.finish()
        cont?.finish()

        if task == nil {
            return lock.withLock { latestText }
        }

        return await withTaskGroup(of: String.self) { group in
            group.addTask {
                await withCheckedContinuation { (waiter: CheckedContinuation<String, Never>) in
                    let alreadyDone: String? = self.lock.withLock {
                        if self.recognitionTask == nil && self.streamContinuation == nil && self.audioEngine == nil {
                            // recognitionTask already cleared; wait only if task is still finalizing
                            self.finalWaiter = waiter
                            return nil
                        }
                        self.finalWaiter = waiter
                        return nil
                    }
                    if let alreadyDone {
                        waiter.resume(returning: alreadyDone)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(1))
                return self.lock.withLock {
                    let w = self.finalWaiter
                    self.finalWaiter = nil
                    let t = self.latestText
                    w?.resume(returning: t)
                    return t
                }
            }
            let first = await group.next() ?? lock.withLock { latestText }
            group.cancelAll()
            return first
        }
    }
}

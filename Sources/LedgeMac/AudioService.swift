import Foundation
import LedgeCore
import LedgeProto

public enum AudioTransport: Sendable, Hashable { case builtIn, usb, bluetooth, airplay, displayPort, hdmi, aggregate, virtual, unknown }

public struct AudioDevice: Sendable, Equatable {
    public var id: String   // device UID
    public var name: String
    public var transport: AudioTransport
    public var hasOutput: Bool
    public init(id: String, name: String, transport: AudioTransport, hasOutput: Bool) {
        self.id = id; self.name = name; self.transport = transport; self.hasOutput = hasOutput
    }
}

public enum InputMuteSupport: Sendable { case settable, volumeOnly, none }

public protocol AudioControlling: Sendable {
    func outputVolume() throws -> Double?            // VirtualMainVolume; nil = device has no software volume
    func setOutputVolume(_ v: Double) throws
    func outputMuted() throws -> Bool?
    func setOutputMuted(_ m: Bool) throws
    func inputMuteSupport() -> InputMuteSupport
    func inputMuted() throws -> Bool?
    func setInputMuted(_ m: Bool) throws             // native mute only
    func inputVolume() throws -> Double?
    func setInputVolume(_ v: Double) throws
    func outputDevices() throws -> [AudioDevice]
    func defaultOutputID() throws -> String?
    func setDefaultOutput(id: String) throws
    var changes: AsyncStream<Void> { get }
}

/// Publishes the `audio` slice and handles `audio.*` actions. Never prompts for any permission.
public final class AudioService: LedgeService {
    public let name = "audio"
    private let engine: AudioEngine

    public convenience init() { self.init(audio: CoreAudioController(), clock: SystemClock()) }

    public init(audio: AudioControlling, clock: LedgeClock) { engine = AudioEngine(audio: audio, clock: clock) }

    public func start(hub: Hub) async { await engine.start(hub: hub) }
    public func stop() async { await engine.stop() }
    public func handle(action: String, params: Data) async throws -> Data? { try await engine.handle(action: action, params: params) }
}

private actor AudioEngine {
    private static let excluded: Set<AudioTransport> = [.aggregate, .virtual, .unknown]
    private static let defaultInputVolume = 0.75

    private let audio: AudioControlling
    private let volumeWriter: WriteCoalescer<Double>
    private let writeFailure = FailureBox()

    private var hub: Hub?
    private var tasks: [Task<Void, Never>] = []
    private var running = false
    private var previousInputVolume: Double?

    init(audio: AudioControlling, clock: LedgeClock) {
        self.audio = audio
        let failure = writeFailure
        volumeWriter = WriteCoalescer(minInterval: 0.05, clock: clock) { v in
            do { try audio.setOutputVolume(v) } catch { failure.set(); throw error }
        }
    }

    func start(hub: Hub) async {
        guard !running else { return }
        running = true
        self.hub = hub
        await hub.publish("audio", status: .loading, message: nil, data: Optional<AudioSlice>.none)
        let changes = audio.changes
        tasks = [Task { [weak self] in
            await self?.refresh()
            for await _ in changes { await self?.refresh() }
        }]
    }

    func stop() {
        running = false
        for t in tasks { t.cancel() }
        tasks = []
    }

    // MARK: actions

    func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "audio.setVolume":
            let p = try decode(AudioSetVolumeParams.self, params)
            guard let v = clampUnit(p.value) else { throw LedgeError(code: .badRequest, message: "value must be a number") }
            guard (try? audio.outputVolume()) != nil else {
                throw LedgeError(code: .unsupported, message: "Output device has no volume control")
            }
            writeFailure.clear()
            await volumeWriter.submit(v)
            if writeFailure.take() { throw LedgeError(code: .internal, message: "Could not set the volume") }
            await refresh()
            return Data("{}".utf8)
        case "audio.setMuted":
            let p = try decode(AudioSetMutedParams.self, params)
            guard (try? audio.outputMuted()) != nil else {
                throw LedgeError(code: .unsupported, message: "Output device has no mute control")
            }
            do { try audio.setOutputMuted(p.muted) } catch { throw LedgeError(code: .internal, message: "Could not change mute") }
            await refresh()
            return Data("{}".utf8)
        case "audio.setInputMuted":
            let p = try decode(AudioSetInputMutedParams.self, params)
            try setInputMuted(p.muted)
            await refresh()
            return Data("{}".utf8)
        case "audio.setOutput":
            let p = try decode(AudioSetOutputParams.self, params)
            let outputs = (try? Self.outputs(audio.outputDevices())) ?? []
            guard outputs.contains(where: { $0.id == p.id }) else { throw LedgeError(code: .notFound, message: "Output device not found") }
            do { try audio.setDefaultOutput(id: p.id) } catch { throw LedgeError(code: .internal, message: "Could not switch the output device") }
            await refresh()
            return Data("{}".utf8)
        default:
            return nil
        }
    }

    private func setInputMuted(_ muted: Bool) throws {
        do {
            switch audio.inputMuteSupport() {
            case .settable:
                try audio.setInputMuted(muted)
            case .volumeOnly:
                let current = try audio.inputVolume() ?? 0
                if muted {
                    if current > 0 { previousInputVolume = current } else if previousInputVolume == nil { previousInputVolume = Self.defaultInputVolume }
                    try audio.setInputVolume(0)
                } else if current == 0 {
                    try audio.setInputVolume(previousInputVolume ?? Self.defaultInputVolume)
                    previousInputVolume = nil
                }
            case .none:
                throw LedgeError(code: .unsupported, message: "This microphone cannot be muted")
            }
        } catch let e as LedgeError {
            throw e
        } catch {
            throw LedgeError(code: .internal, message: "Could not change microphone mute")
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
    }

    // MARK: slice

    private static func outputs(_ devices: [AudioDevice]) -> [AudioDevice] {
        devices.filter { $0.hasOutput && !excluded.contains($0.transport) }
    }

    private func refresh() async {
        guard running, let hub else { return }
        do {
            guard let defaultID = try audio.defaultOutputID() else {
                await hub.publish("audio", status: .unavailable, message: "No audio output device", data: Optional<AudioSlice>.none)
                return
            }
            let outputs = Self.outputs(try audio.outputDevices()).map { AudioOutput(id: $0.id, name: $0.name, active: $0.id == defaultID) }
            let inputMuted: Bool?
            switch audio.inputMuteSupport() {
            case .settable: inputMuted = try audio.inputMuted()
            case .volumeOnly: inputMuted = try audio.inputVolume().map { $0 == 0 }
            case .none: inputMuted = nil
            }
            let slice = AudioSlice(outputVolume: try audio.outputVolume(), outputMuted: try audio.outputMuted(),
                                   inputMuted: inputMuted, outputs: outputs)
            await hub.publish("audio", status: .ok, message: nil, data: slice)
        } catch {
            await hub.publish("audio", status: .error, message: "Audio state could not be read", data: Optional<AudioSlice>.none)
        }
    }
}

/// Set by a coalesced write that threw; read once by the action that submitted it.
final class FailureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var failed = false
    func set() { lock.withLock { failed = true } }
    func clear() { lock.withLock { failed = false } }
    func take() -> Bool { lock.withLock { let f = failed; failed = false; return f } }
}

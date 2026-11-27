import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeMac

/// In-memory CoreAudio double. Never touches the real audio hardware.
final class AudioControllerFake: AudioControlling, @unchecked Sendable {
    private let lock = NSLock()
    private let clock: LedgeClock
    private let continuation: AsyncStream<Void>.Continuation
    let changes: AsyncStream<Void>

    private var _volume: Double? = 0.5
    private var _muted: Bool? = false
    private var _support: InputMuteSupport = .settable
    private var _inputMuted: Bool? = false
    private var _inputVolume: Double? = 0.8
    private var _devices: [AudioDevice] = [AudioDevice(id: "uid-speakers", name: "Speakers", transport: .builtIn, hasOutput: true)]
    private var _defaultID: String? = "uid-speakers"
    private var _volumeWrites: [(value: Double, at: Date)] = []
    private var _inputVolumeWrites: [Double] = []
    private var _inputMuteWrites: [Bool] = []
    private var _outputMuteWrites: [Bool] = []
    private var _defaultWrites: [String] = []

    init(clock: LedgeClock = SystemClock()) {
        self.clock = clock
        (changes, continuation) = AsyncStream<Void>.makeStream()
    }

    func emitChange() { continuation.yield() }

    var volume: Double? { get { lock.withLock { _volume } } set { lock.withLock { _volume = newValue } } }
    var muted: Bool? { get { lock.withLock { _muted } } set { lock.withLock { _muted = newValue } } }
    var support: InputMuteSupport { get { lock.withLock { _support } } set { lock.withLock { _support = newValue } } }
    var inputMutedValue: Bool? { get { lock.withLock { _inputMuted } } set { lock.withLock { _inputMuted = newValue } } }
    var inputVolumeValue: Double? { get { lock.withLock { _inputVolume } } set { lock.withLock { _inputVolume = newValue } } }
    var devices: [AudioDevice] { get { lock.withLock { _devices } } set { lock.withLock { _devices = newValue } } }
    var defaultID: String? { get { lock.withLock { _defaultID } } set { lock.withLock { _defaultID = newValue } } }
    var volumeWrites: [(value: Double, at: Date)] { lock.withLock { _volumeWrites } }
    var inputVolumeWrites: [Double] { lock.withLock { _inputVolumeWrites } }
    var inputMuteWrites: [Bool] { lock.withLock { _inputMuteWrites } }
    var outputMuteWrites: [Bool] { lock.withLock { _outputMuteWrites } }
    var defaultWrites: [String] { lock.withLock { _defaultWrites } }

    func outputVolume() throws -> Double? { volume }
    func setOutputVolume(_ v: Double) throws {
        let now = clock.now()
        lock.withLock { _volumeWrites.append((v, now)); _volume = v }
        emitChange()
    }
    func outputMuted() throws -> Bool? { muted }
    func setOutputMuted(_ m: Bool) throws { lock.withLock { _outputMuteWrites.append(m); _muted = m }; emitChange() }
    func inputMuteSupport() -> InputMuteSupport { support }
    func inputMuted() throws -> Bool? { inputMutedValue }
    func setInputMuted(_ m: Bool) throws { lock.withLock { _inputMuteWrites.append(m); _inputMuted = m }; emitChange() }
    func inputVolume() throws -> Double? { inputVolumeValue }
    func setInputVolume(_ v: Double) throws { lock.withLock { _inputVolumeWrites.append(v); _inputVolume = v }; emitChange() }
    func outputDevices() throws -> [AudioDevice] { devices }
    func defaultOutputID() throws -> String? { defaultID }
    func setDefaultOutput(id: String) throws { lock.withLock { _defaultWrites.append(id); _defaultID = id }; emitChange() }
}

struct AudioHarness {
    let service: AudioService
    let fake: AudioControllerFake
    let clock: ManualClock
    let hub: Hub

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-audio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        hub = Hub(paths: Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot")))
        clock = ManualClock()
        fake = AudioControllerFake(clock: clock)
        service = AudioService(audio: fake, clock: clock)
    }

    func start() async { await hub.setServices([service]); await service.start(hub: hub) }

    func slice(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status != .loading }) async -> AnySliceEnvelope? {
        await macWaitSlice(hub, "audio", predicate)
    }

    func audio(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status == .ok }) async -> AudioSlice? {
        await slice(predicate)?.decoded(AudioSlice.self)
    }

    func call(_ action: String, _ json: String) async throws -> Data? {
        try await service.handle(action: action, params: Data(json.utf8))
    }
}

// MARK: shared helpers for the N2 test files (all prefixed `mac`, the target is shared with N1/N3-N6)

/// Polls the hub until `predicate` holds for the slice envelope, bounded at 3 s.
func macWaitSlice(_ hub: Hub, _ name: String, _ predicate: @Sendable (AnySliceEnvelope) -> Bool = { _ in true }) async -> AnySliceEnvelope? {
    let deadline = Date().addingTimeInterval(3)
    while Date() < deadline {
        if let env = await hub.snapshot()[name], predicate(env) { return env }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await hub.snapshot()[name]
}

/// Advances the manual clock by `step` whenever something sleeps on it, until `condition` holds (bounded).
@discardableResult
func macDrive(_ clock: ManualClock, step: Duration = .milliseconds(50), until condition: @Sendable () -> Bool) async -> Bool {
    for _ in 0..<600 {
        if condition() { return true }
        if clock.sleeperCount > 0 { clock.advance(by: step) } else { try? await Task.sleep(for: .milliseconds(5)) }
    }
    return condition()
}

/// Expects the body to throw a `LedgeError` with `code`; returns the error for message checks.
@discardableResult
func macThrownError(_ body: () async throws -> Data?) async -> LedgeError? {
    do { _ = try await body(); return nil } catch let e as LedgeError { return e } catch { return nil }
}

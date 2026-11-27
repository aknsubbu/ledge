import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeMac

/// Fake `DisplayServices` shim. Never touches a real display.
final class DisplayBrightnessFake: BrightnessControlling, @unchecked Sendable {
    private let lock = NSLock()
    private let clock: LedgeClock
    private var _available = true
    private var _builtIn = true
    private var _value: Double? = 0.5
    private var _setResult = true
    private var _writes: [(value: Double, at: Date)] = []

    init(clock: LedgeClock = SystemClock()) { self.clock = clock }

    var isAvailable: Bool { get { lock.withLock { _available } } set { lock.withLock { _available = newValue } } }
    var hasBuiltInDisplay: Bool { get { lock.withLock { _builtIn } } set { lock.withLock { _builtIn = newValue } } }
    var value: Double? { get { lock.withLock { _value } } set { lock.withLock { _value = newValue } } }
    var setResult: Bool { get { lock.withLock { _setResult } } set { lock.withLock { _setResult = newValue } } }
    var writes: [(value: Double, at: Date)] { lock.withLock { _writes } }

    func brightness() -> Double? { value }
    func setBrightness(_ v: Double) -> Bool {
        let now = clock.now()
        return lock.withLock {
            _writes.append((v, now))
            if _setResult { _value = v }
            return _setResult
        }
    }
}

struct DisplayHarness {
    let service: DisplayService
    let fake: DisplayBrightnessFake
    let keepAwake: KeepAwakeState
    let clock: ManualClock
    let hub: Hub

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-display-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        hub = Hub(paths: Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot")))
        clock = ManualClock()
        fake = DisplayBrightnessFake(clock: clock)
        keepAwake = KeepAwakeState()
        service = DisplayService(brightness: fake, keepAwake: keepAwake, clock: clock)
    }

    func start() async { await hub.setServices([service]); await service.start(hub: hub) }

    func slice(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status != .loading }) async -> AnySliceEnvelope? {
        await macWaitSlice(hub, "display", predicate)
    }

    func display(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status == .ok }) async -> DisplaySlice? {
        await slice(predicate)?.decoded(DisplaySlice.self)
    }

    func call(_ action: String, _ json: String = "{}") async throws -> Data? {
        try await service.handle(action: action, params: Data(json.utf8))
    }
}

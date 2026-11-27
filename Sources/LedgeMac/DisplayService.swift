import Foundation
import LedgeCore
import LedgeProto

/// Publishes the `display` slice (the only publisher of it) and handles `display.setBrightness`.
/// `display.keepAwake` mirrors `KeepAwakeState`, which `PowerActionsService` owns. `display.sleep` is not handled
/// here (PowerActionsService owns pmset).
public final class DisplayService: LedgeService {
    public let name = "display"
    private let engine: DisplayEngine

    public convenience init() { self.init(brightness: DisplayServicesBrightness(), keepAwake: .shared, clock: SystemClock()) }

    public init(brightness: BrightnessControlling, keepAwake: KeepAwakeState, clock: LedgeClock) {
        engine = DisplayEngine(brightness: brightness, keepAwake: keepAwake, clock: clock)
    }

    public func start(hub: Hub) async { await engine.start(hub: hub) }
    public func stop() async { await engine.stop() }
    public func handle(action: String, params: Data) async throws -> Data? { try await engine.handle(action: action, params: params) }
}

private actor DisplayEngine {
    private static let pollInterval: Duration = .seconds(5)

    private let brightness: BrightnessControlling
    private let keepAwake: KeepAwakeState
    private let clock: LedgeClock
    private let writeFailure = FailureBox()
    private let writer: WriteCoalescer<Double>

    private var hub: Hub?
    private var tasks: [Task<Void, Never>] = []
    private var running = false

    init(brightness: BrightnessControlling, keepAwake: KeepAwakeState, clock: LedgeClock) {
        self.brightness = brightness
        self.keepAwake = keepAwake
        self.clock = clock
        let failure = writeFailure
        writer = WriteCoalescer(minInterval: 0.05, clock: clock) { v in
            if !brightness.setBrightness(v) { failure.set() }
        }
    }

    func start(hub: Hub) async {
        guard !running else { return }
        running = true
        self.hub = hub
        await hub.publish("display", status: .loading, message: nil, data: Optional<DisplaySlice>.none)
        let changes = await keepAwake.changes        // subscribe before the first refresh so no change is missed
        let clock = self.clock
        tasks = [
            Task { [weak self] in
                await self?.refresh()
                while !Task.isCancelled {
                    do { try await clock.sleep(for: Self.pollInterval) } catch { return }
                    await self?.refresh()
                }
            },
            Task { [weak self] in for await _ in changes { await self?.refresh() } },
        ]
    }

    func stop() {
        running = false
        for t in tasks { t.cancel() }
        tasks = []
    }

    func handle(action: String, params: Data) async throws -> Data? {
        guard action == "display.setBrightness" else { return nil }   // display.sleep belongs to PowerActionsService
        let p: DisplaySetBrightnessParams
        do { p = try JSONDecoder().decode(DisplaySetBrightnessParams.self, from: params) } catch {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
        guard let v = clampUnit(p.value) else { throw LedgeError(code: .badRequest, message: "value must be a number") }
        // No built-in display (lid closed) is the normal case here, not an error state; externals need DDC.
        guard brightness.hasBuiltInDisplay else {
            throw LedgeError(code: .unavailable, message: "No built-in display is online; external displays are not supported")
        }
        guard brightness.isAvailable else { throw LedgeError(code: .unsupported, message: "Brightness control is not available on this Mac") }
        writeFailure.clear()
        await writer.submit(v)
        if writeFailure.take() { throw LedgeError(code: .internal, message: "Could not set the brightness") }
        await refresh()
        return Data("{}".utf8)
    }

    private func refresh() async {
        guard running, let hub else { return }
        let builtIn = brightness.hasBuiltInDisplay
        let value = (builtIn && brightness.isAvailable) ? brightness.brightness() : nil
        let awake = await keepAwake.on
        await hub.publish("display", status: .ok, message: nil, data: DisplaySlice(brightness: value, builtIn: builtIn, keepAwake: awake))
    }
}

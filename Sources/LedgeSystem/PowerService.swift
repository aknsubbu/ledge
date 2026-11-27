import Foundation
import LedgeCore
import LedgeProto

/// `power` slice: battery percent, source and time remaining. Republishes on IOPS change and on a 60 s fallback tick,
/// and only when the value changes. A Mac without an internal battery publishes `unavailable` ("No battery").
public actor PowerService: LedgeService {
    public nonisolated let name = "power"

    static let fallbackInterval: Duration = .seconds(60)
    static let noBatteryMessage = "No battery"

    private enum Last: Equatable {
        case battery(PowerSlice)
        case absent
    }

    private let source: PowerSourceReading
    private let clock: LedgeClock
    private var hub: Hub?
    private var observer: AnyObject?
    private var last: Last?
    private var tasks: [Task<Void, Never>] = []

    public init() {
        self.init(source: IOKitPowerSourceReader(), clock: SystemClock())
    }

    init(source: PowerSourceReading, clock: LedgeClock = SystemClock()) {
        self.source = source
        self.clock = clock
    }

    public func start(hub: Hub) async {
        attach(hub: hub)
        observer = source.observe { [weak self] in
            Task { await self?.refresh() }
        }
        let loop = Task {
            while !Task.isCancelled {
                await self.refresh()
                try? await self.clock.sleep(for: Self.fallbackInterval)
            }
        }
        tasks = [loop]
    }

    public func stop() async {
        tasks.forEach { $0.cancel() }
        tasks = []
        observer = nil
    }

    public func handle(action: String, params: Data) async throws -> Data? { nil }

    // MARK: internal (tests use these through @testable import)

    func attach(hub: Hub) {
        self.hub = hub
    }

    /// Reads the sources once and publishes only if the result differs from the last publish.
    func refresh() async {
        let next = PowerMapper.map(source.sources()).map(Last.battery) ?? .absent
        guard next != last else { return }
        last = next
        switch next {
        case .battery(let slice):
            await hub?.publish(name, status: .ok, message: nil, data: slice)
        case .absent:
            await hub?.publish(name, status: .unavailable, message: Self.noBatteryMessage, data: PowerSlice?.none)
        }
    }
}

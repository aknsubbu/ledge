import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeSystem

/// Scripted power source: `set` replaces the reading, `fire` simulates an IOPS change notification.
final class FakePowerSource: PowerSourceReading, @unchecked Sendable {
    private let lock = NSLock()
    private var infos: [PowerSourceInfo]
    private var onChange: (@Sendable () -> Void)?
    private(set) var readCount = 0
    private(set) var observeCount = 0
    private(set) var tokenReleased = false

    init(_ infos: [PowerSourceInfo] = []) { self.infos = infos }

    func set(_ newInfos: [PowerSourceInfo]) { lock.withLock { infos = newInfos } }

    func fire() {
        let callback = lock.withLock { onChange }
        callback?()
    }

    func sources() -> [PowerSourceInfo] {
        lock.withLock { readCount += 1; return infos }
    }

    func observe(_ onChange: @escaping @Sendable () -> Void) -> AnyObject? {
        lock.withLock { observeCount += 1; self.onChange = onChange }
        return FakeObserverToken { [self] in lock.withLock { tokenReleased = true } }
    }
}

final class FakeObserverToken {
    private let onDeinit: @Sendable () -> Void
    init(onDeinit: @escaping @Sendable () -> Void) { self.onDeinit = onDeinit }
    deinit { onDeinit() }
}

func makePowerHub(clock: LedgeClock) -> Hub {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-power-\(UUID().uuidString)")
    return Hub(paths: Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot")), clock: clock)
}

func currentPower(_ hub: Hub) async -> PowerSlice? {
    guard let data = await hub.snapshot()["power"]?.data else { return nil }
    return try? JSONDecoder().decode(PowerSlice.self, from: JSONEncoder().encode(data))
}

/// Yields to the cooperative pool until `condition` holds (bounded, so a broken test fails rather than hangs).
func waitUntil(_ condition: () async -> Bool) async {
    for _ in 0..<10_000 {
        if await condition() { return }
        await Task.yield()
    }
}

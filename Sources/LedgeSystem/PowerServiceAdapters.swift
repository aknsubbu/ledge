import Foundation
import IOKit.ps

/// One IOPS power-source description. Missing numeric keys default to `0` for capacities and `-1` for times,
/// so an absent value never reads as a real zero.
struct PowerSourceInfo: Sendable, Equatable {
    var type: String
    var powerSourceState: String
    var currentCapacity: Int
    var maxCapacity: Int
    var isCharging: Bool
    var isCharged: Bool
    var timeToEmpty: Int
    var timeToFull: Int

    init(
        type: String, powerSourceState: String, currentCapacity: Int, maxCapacity: Int,
        isCharging: Bool, isCharged: Bool, timeToEmpty: Int, timeToFull: Int
    ) {
        self.type = type
        self.powerSourceState = powerSourceState
        self.currentCapacity = currentCapacity
        self.maxCapacity = maxCapacity
        self.isCharging = isCharging
        self.isCharged = isCharged
        self.timeToEmpty = timeToEmpty
        self.timeToFull = timeToFull
    }

    /// Parses a `IOPSGetPowerSourceDescription` dictionary. Keys are the `kIOPS…Key` string values.
    init(description d: [String: Any]) {
        type = d["Type"] as? String ?? ""  // kIOPSTypeKey
        powerSourceState = d["Power Source State"] as? String ?? ""  // kIOPSPowerSourceStateKey
        currentCapacity = d["Current Capacity"] as? Int ?? 0  // kIOPSCurrentCapacityKey
        maxCapacity = d["Max Capacity"] as? Int ?? 0  // kIOPSMaxCapacityKey
        isCharging = d["Is Charging"] as? Bool ?? false  // kIOPSIsChargingKey
        isCharged = d["Is Charged"] as? Bool ?? false  // kIOPSIsChargedKey
        timeToEmpty = d["Time to Empty"] as? Int ?? -1  // kIOPSTimeToEmptyKey
        timeToFull = d["Time to Full Charge"] as? Int ?? -1  // kIOPSTimeToFullChargeKey
    }
}

/// Reads power sources and reports changes. Real: IOPS. Tests: `FakePowerSource`.
protocol PowerSourceReading: Sendable {
    func sources() -> [PowerSourceInfo]
    /// Calls `onChange` on the main run loop when power sources change. The returned token keeps the observation alive.
    func observe(_ onChange: @escaping @Sendable () -> Void) -> AnyObject?
}

struct IOKitPowerSourceReader: PowerSourceReading {
    func sources() -> [PowerSourceInfo] {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return [] }
        guard let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return [] }
        return list.compactMap { ps in
            guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] else {
                return nil
            }
            return PowerSourceInfo(description: desc)
        }
    }

    func observe(_ onChange: @escaping @Sendable () -> Void) -> AnyObject? {
        let context = Unmanaged.passRetained(PowerChangeBox(onChange)).toOpaque()
        let created = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            Unmanaged<PowerChangeBox>.fromOpaque(ctx).takeUnretainedValue().fire()
        }, context)
        guard let source = created?.takeRetainedValue() else {
            Unmanaged<PowerChangeBox>.fromOpaque(context).release()
            return nil
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return PowerObserverToken(source: source, context: context)
    }
}

/// Boxed closure handed to the C callback through the context pointer.
private final class PowerChangeBox {
    private let onChange: @Sendable () -> Void
    init(_ onChange: @escaping @Sendable () -> Void) { self.onChange = onChange }
    func fire() { onChange() }
}

/// Removes the run-loop source and releases the box when the service drops the observation.
private final class PowerObserverToken {
    private let source: CFRunLoopSource
    private let context: UnsafeMutableRawPointer

    init(source: CFRunLoopSource, context: UnsafeMutableRawPointer) {
        self.source = source
        self.context = context
    }

    deinit {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFRunLoopSourceInvalidate(source)
        Unmanaged<PowerChangeBox>.fromOpaque(context).release()
    }
}

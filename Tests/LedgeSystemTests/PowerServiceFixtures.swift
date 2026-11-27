import Foundation
@testable import LedgeSystem

/// Literal `PowerSourceInfo` values shaped like IOPS descriptions (no hardware needed).
enum PowerFixtures {
    static let acCharging = PowerSourceInfo(
        type: "InternalBattery", powerSourceState: "AC Power", currentCapacity: 62, maxCapacity: 100,
        isCharging: true, isCharged: false, timeToEmpty: -1, timeToFull: 85)

    static let discharging41 = PowerSourceInfo(
        type: "InternalBattery", powerSourceState: "Battery Power", currentCapacity: 41, maxCapacity: 100,
        isCharging: false, isCharged: false, timeToEmpty: 200, timeToFull: -1)

    static let dischargingUnknownTime = PowerSourceInfo(
        type: "InternalBattery", powerSourceState: "Battery Power", currentCapacity: 41, maxCapacity: 100,
        isCharging: false, isCharged: false, timeToEmpty: -1, timeToFull: -1)

    static let fullyCharged = PowerSourceInfo(
        type: "InternalBattery", powerSourceState: "AC Power", currentCapacity: 100, maxCapacity: 100,
        isCharging: false, isCharged: true, timeToEmpty: -1, timeToFull: 0)

    static let ups = PowerSourceInfo(
        type: "UPS", powerSourceState: "AC Power", currentCapacity: 50, maxCapacity: 100,
        isCharging: false, isCharged: false, timeToEmpty: -1, timeToFull: -1)
}

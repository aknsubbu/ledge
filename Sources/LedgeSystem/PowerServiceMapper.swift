import Foundation
import LedgeProto

/// Pure mapping from IOPS descriptions to the `power` slice. Only the `InternalBattery` entry counts.
enum PowerMapper {
    static func map(_ infos: [PowerSourceInfo]) -> PowerSlice? {
        guard let battery = infos.first(where: { $0.type == "InternalBattery" }) else { return nil }
        let percent: Int? = battery.maxCapacity > 0
            ? Int((Double(battery.currentCapacity) / Double(battery.maxCapacity) * 100).rounded())
            : nil
        let charging = battery.isCharging && !battery.isCharged
        let remaining = charging ? battery.timeToFull : battery.timeToEmpty
        // -1 means "estimating"; a zero is not a real estimate either, so neither is shown as a number.
        let minutes: Int? = (battery.isCharged || remaining <= 0) ? nil : remaining
        return PowerSlice(
            percent: percent,
            source: battery.powerSourceState == "AC Power" ? .ac : .battery,
            charging: charging,
            minutesRemaining: minutes)
    }
}

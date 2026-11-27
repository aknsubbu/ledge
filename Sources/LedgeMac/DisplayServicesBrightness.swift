import Foundation

public protocol BrightnessControlling: Sendable {
    var isAvailable: Bool { get }
    var hasBuiltInDisplay: Bool { get }
    func brightness() -> Double?
    func setBrightness(_ v: Double) -> Bool
}

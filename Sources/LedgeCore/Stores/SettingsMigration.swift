import Foundation
import LedgeProto

/// Upgrades an on-disk settings value one version at a time: `steps[v]` turns version `v` into `v + 1`.
public struct SettingsMigration: Sendable {
    public typealias Step = @Sendable (JSONValue) throws -> JSONValue

    public static let steps: [Int: Step] = [:]
    public static let currentVersion = 1

    public var steps: [Int: Step]
    public var currentVersion: Int

    public init(steps: [Int: Step] = SettingsMigration.steps, currentVersion: Int = SettingsMigration.currentVersion) {
        self.steps = steps
        self.currentVersion = currentVersion
    }

    public func migrate(_ value: JSONValue, from version: Int) throws -> JSONValue {
        var result = value
        var at = version
        while at < currentVersion {
            guard let step = steps[at] else {
                throw LedgeError(code: .internal, message: "no settings migration from version \(at)")
            }
            result = try step(result)
            at += 1
        }
        return result
    }
}

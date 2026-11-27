import CoreGraphics
import Foundation

public protocol BrightnessControlling: Sendable {
    var isAvailable: Bool { get }
    var hasBuiltInDisplay: Bool { get }
    func brightness() -> Double?
    func setBrightness(_ v: Double) -> Bool
}

/// Private `DisplayServices` shim (P3: dlopen/dlsym resolve on this macOS). Every symbol is optional: a missing
/// symbol or a non-zero return means "unavailable", never a crash. The target is always the display for which
/// `CGDisplayIsBuiltin` is true, never `CGMainDisplayID()` (the main display here is an external monitor), and it is
/// re-resolved on every call because the built-in display comes and goes with the lid.
public final class DisplayServicesBrightness: BrightnessControlling, @unchecked Sendable {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private let getFn: GetFn?
    private let setFn: SetFn?

    public init() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        if let handle = dlopen(path, RTLD_LAZY) {
            getFn = dlsym(handle, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: GetFn.self) }
            setFn = dlsym(handle, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: SetFn.self) }
        } else {
            getFn = nil
            setFn = nil
        }
    }

    public var isAvailable: Bool { getFn != nil && setFn != nil }
    public var hasBuiltInDisplay: Bool { Self.builtInDisplayID() != nil }

    public func brightness() -> Double? {
        guard let getFn, let id = Self.builtInDisplayID() else { return nil }
        var value: Float = 0
        guard getFn(id, &value) == 0, value.isFinite else { return nil }
        return Double(min(1, max(0, value)))
    }

    public func setBrightness(_ v: Double) -> Bool {
        guard let setFn, let id = Self.builtInDisplayID(), v.isFinite else { return false }
        return setFn(id, Float(min(1, max(0, v)))) == 0
    }

    static func builtInDisplayID() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }
}

import Foundation
import CoreGraphics

/// JSON-lines writer. One object per line, written with a single write(2) so a crash never loses earlier lines.
final class JSONLog {
    static let shared = JSONLog()
    private var fd: Int32 = -1
    private let lock = NSLock()
    private let t0 = ProcessInfo.processInfo.systemUptime
    private let fmt: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private(set) var path = ""

    func open(_ p: String) {
        path = p
        try? FileManager.default.createDirectory(at: URL(fileURLWithPath: p).deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        fd = Darwin.open(p, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        if fd < 0 { FileHandle.standardError.write(Data("cannot open log \(p)\n".utf8)) }
    }

    func write(_ kind: String, _ fields: [String: Any] = [:]) {
        lock.lock(); defer { lock.unlock() }
        var o = (clean(fields) as? [String: Any]) ?? [:]
        o["kind"] = kind
        o["t"] = fmt.string(from: Date())
        o["up"] = (((ProcessInfo.processInfo.systemUptime - t0) * 1000).rounded()) / 1000
        guard fd >= 0,
              var data = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return }
        data.append(0x0A)
        data.withUnsafeBytes { _ = Darwin.write(fd, $0.baseAddress, $0.count) }
    }
}

func rectDict(_ r: CGRect) -> [String: Any] {
    ["x": r.origin.x, "y": r.origin.y, "w": r.size.width, "h": r.size.height]
}

/// Make any value JSON-safe (no NaN/inf, no CGRect, no unknown objects).
func clean(_ v: Any) -> Any {
    switch v {
    case is NSNull: return v
    case let s as String: return s
    // NSNumber first: a JS 1 or 0 must stay a number, not bridge to Bool.
    case let n as NSNumber:
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        return n.doubleValue.isFinite ? n : NSNull()
    case let b as Bool: return b
    case let d as Double: return d.isFinite ? d : NSNull()
    case let f as CGFloat: return f.isFinite ? Double(f) : NSNull()
    case let i as Int: return i
    case let u as UInt32: return u
    case let r as CGRect: return rectDict(r)
    case let s as CGSize: return ["w": s.width, "h": s.height]
    case let p as CGPoint: return ["x": p.x, "y": p.y]
    case let d as [String: Any]: return d.mapValues { clean($0) }
    case let a as [Any]: return a.map { clean($0) }
    default: return "\(v)"
    }
}

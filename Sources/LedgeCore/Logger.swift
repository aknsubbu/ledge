import Foundation

public enum LogLevel: String, Sendable, Comparable, CaseIterable {
    case debug, info, warn, error
    private var rank: Int { Self.allCases.firstIndex(of: self)! }
    public static func < (a: LogLevel, b: LogLevel) -> Bool { a.rank < b.rank }
}

/// Redaction rule: callers never pass `tool_input`, commands or prompt text. Log the tool name and a length.
public protocol LedgeLogging: Sendable {
    func log(_ level: LogLevel, _ message: String)
}

public struct NullLogger: LedgeLogging {
    public init() {}
    public func log(_ level: LogLevel, _ message: String) {}
}

/// Writes `LEVEL message` lines to stderr at or above `minimum`.
public struct StderrLogger: LedgeLogging {
    public var minimum: LogLevel
    public init(minimum: LogLevel = .info) { self.minimum = minimum }
    public func log(_ level: LogLevel, _ message: String) {
        guard level >= minimum else { return }
        FileHandle.standardError.write(Data("\(level.rawValue.uppercased()) \(message)\n".utf8))
    }
}

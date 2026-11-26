import Foundation

public enum SliceStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case ok, loading, denied, unavailable, error
}

/// The 25 slice names of the contract (index 3.2).
public enum SliceName: String, Codable, Sendable, CaseIterable {
    case system, procs, servers, repos, claude, usage, calendar, reminders, weather, power
    case media, audio, display, focus, windows, clipboard, camera, permissions, layout
    case settings, modes, note, timer, lan, appinfo
}

/// `Slice<T>` of index 3.1. `data` is absent for every non-ok status.
public struct SliceEnvelope<T: Codable & Sendable>: Codable, Sendable {
    public var rev: Int
    public var status: SliceStatus
    public var message: String?
    public var updatedAt: Int   // unix seconds
    public var data: T?

    public init(rev: Int, status: SliceStatus, message: String? = nil, updatedAt: Int, data: T? = nil) {
        self.rev = rev
        self.status = status
        self.message = message
        self.updatedAt = updatedAt
        self.data = data
    }
}
extension SliceEnvelope: Equatable where T: Equatable {}

/// `layout` slice: 6x4 grid placement per widget key, `[x, y, w, h]`.
public struct LayoutSlice: Codable, Sendable, Equatable {
    public var version: Int
    public var placed: [String: [Int]]
    public init(version: Int = 1, placed: [String: [Int]] = [:]) {
        self.version = version
        self.placed = placed
    }
}

/// Claude Code terminal kinds. Unknown raw values decode to `.unknown` (forward compatibility).
public enum TerminalKind: String, Codable, Sendable, Equatable, CaseIterable {
    case terminalApp, iterm, tmux, vscode, unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TerminalKind(rawValue: raw) ?? .unknown
    }
}

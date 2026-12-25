import AppKit
import Foundation

public struct PasteboardSnapshot: Sendable, Equatable {
    public var changeCount: Int
    public var types: [String]
    public var text: String?

    public init(changeCount: Int, types: [String], text: String?) {
        self.changeCount = changeCount
        self.types = types
        self.text = text
    }
}

public enum PasteboardAccess: Sendable, Equatable {
    case allowed
    case denied
}

public protocol PasteboardReading: Sendable {
    var changeCount: Int { get }
    func snapshot() -> PasteboardSnapshot
    func access() -> PasteboardAccess
}

public protocol PasteboardWriting: Sendable {
    @discardableResult
    func write(_ text: String) -> Int
    /// Returns the new change count, or nil when the pasteboard did not take the picture.
    func write(png: Data) -> Int?
}

/// Real `NSPasteboard.general` adapter. Never extracts string data when a concealed or transient
/// pasteboard marker type is present.
public struct SystemPasteboardAdapter: PasteboardReading, PasteboardWriting {
    private static let concealedType = "org.nspasteboard.ConcealedType"
    private static let transientType = "org.nspasteboard.TransientType"

    public init() {}

    public var changeCount: Int {
        NSPasteboard.general.changeCount
    }

    public func access() -> PasteboardAccess {
        if #available(macOS 15.4, *) {
            return NSPasteboard.general.accessBehavior == .alwaysDeny ? .denied : .allowed
        }
        return .allowed
    }

    public func snapshot() -> PasteboardSnapshot {
        let pb = NSPasteboard.general
        let count = pb.changeCount
        let types = pb.types?.map(\.rawValue) ?? []
        if types.contains(Self.concealedType) || types.contains(Self.transientType) {
            return PasteboardSnapshot(changeCount: count, types: types, text: nil)
        }
        let text = pb.string(forType: .string)
        return PasteboardSnapshot(changeCount: count, types: types, text: text)
    }

    @discardableResult
    public func write(_ text: String) -> Int {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        return pb.changeCount
    }

    public func write(png: Data) -> Int? {
        Self.write(png: png, to: .general)
    }

    static func write(png: Data, to pb: NSPasteboard) -> Int? {
        pb.clearContents()
        guard pb.setData(png, forType: .png) else { return nil }
        return pb.changeCount
    }
}

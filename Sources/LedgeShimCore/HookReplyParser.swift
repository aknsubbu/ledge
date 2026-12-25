/// Turns the ingest server's `200 {"decision":…,"message":…}` body into the bytes `ledge-hook` prints.
/// The message is spliced as the server's own string literal (escaping is never redone) after checking that it is
/// a well-formed JSON string, so stdout is always valid JSON.
public enum HookReplyParser {
    public static func stdout(forReplyBody body: [UInt8]) -> [UInt8]? {
        let (decision, message, updates) = parse(body)
        return AgentReply.stdout(.claude, decision, message: message, updates: updates)
    }

    static func parse(_ body: [UInt8]) -> (AgentReply.Decision, [UInt8]?, [UInt8]?) {
        guard let (name, message, updates) = scan(body), let decision = AgentReply.Decision(rawValue: name) else {
            return (.none, nil, nil)
        }
        return (decision, message, updates)
    }

    /// (decision string, raw message literal without quotes, raw permissions array) from the top-level object.
    private static func scan(_ b: [UInt8]) -> (String, [UInt8]?, [UInt8]?)? {
        var i = 0
        func ws() { while i < b.count, b[i] == 32 || b[i] == 9 || b[i] == 10 || b[i] == 13 { i += 1 } }
        /// Parses a string literal at `i`; returns the inner byte range (validated) and advances past the closing quote.
        func string() -> Range<Int>? {
            guard i < b.count, b[i] == UInt8(ascii: "\"") else { return nil }
            i += 1
            let start = i
            while i < b.count {
                let c = b[i]
                if c == UInt8(ascii: "\"") { let r = start..<i; i += 1; return validUTF8(b[r]) ? r : nil }
                if c < 0x20 { return nil }
                if c == UInt8(ascii: "\\") {
                    guard i + 1 < b.count else { return nil }
                    switch b[i + 1] {
                    case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"), UInt8(ascii: "b"), UInt8(ascii: "f"),
                         UInt8(ascii: "n"), UInt8(ascii: "r"), UInt8(ascii: "t"): i += 2
                    case UInt8(ascii: "u"):
                        guard i + 5 < b.count, b[(i + 2)...(i + 5)].allSatisfy(isHex) else { return nil }
                        i += 6
                    default: return nil
                    }
                } else { i += 1 }
            }
            return nil
        }
        /// Skips any JSON value (strings are scanned so braces inside them do not count).
        func skipValue() -> Bool {
            guard i < b.count else { return false }
            if b[i] == UInt8(ascii: "\"") { return string() != nil }
            if b[i] == UInt8(ascii: "{") || b[i] == UInt8(ascii: "[") {
                var depth = 0
                while i < b.count {
                    let c = b[i]
                    if c == UInt8(ascii: "\"") { guard string() != nil else { return false }; continue }
                    if c == UInt8(ascii: "{") || c == UInt8(ascii: "[") { depth += 1 }
                    if c == UInt8(ascii: "}") || c == UInt8(ascii: "]") { depth -= 1; if depth == 0 { i += 1; return true } }
                    i += 1
                }
                return false
            }
            let start = i
            while i < b.count, !(b[i] == UInt8(ascii: ",") || b[i] == UInt8(ascii: "}") || b[i] == 32 || b[i] == 10 || b[i] == 13 || b[i] == 9) { i += 1 }
            return i > start
        }

        ws()
        guard i < b.count, b[i] == UInt8(ascii: "{") else { return nil }
        i += 1
        var decision: String?
        var message: [UInt8]?
        var updates: [UInt8]?
        var sawUpdates = false
        ws()
        if i < b.count, b[i] == UInt8(ascii: "}") { return nil }
        while true {
            ws()
            guard let key = string() else { return nil }
            ws()
            guard i < b.count, b[i] == UInt8(ascii: ":") else { return nil }
            i += 1
            ws()
            let name = Array(b[key])
            if name == Array("decision".utf8) || name == Array("message".utf8), i < b.count, b[i] == UInt8(ascii: "\"") {
                let at = i
                if let v = string() {
                    if name == Array("decision".utf8) { decision = String(decoding: b[v], as: UTF8.self) } else { message = Array(b[v]) }
                } else if name == Array("message".utf8) {
                    // malformed message literal: drop it (default text is used) but keep scanning for `decision`
                    i = at + 1
                    while i < b.count, b[i] != UInt8(ascii: "\"") { i += b[i] == UInt8(ascii: "\\") ? 2 : 1 }
                    guard i < b.count else { return nil }
                    i += 1
                } else { return nil }
            } else {
                let start = i
                guard skipValue() else { return nil }
                if name == Array("updatedPermissions".utf8) {
                    let bytes = b[start..<i]
                    if !sawUpdates, let objects = HookEnvelope.strictJSON(bytes) as? [[String: Any]], !objects.isEmpty {
                        updates = Array(bytes)
                    } else {
                        updates = nil
                    }
                    sawUpdates = true
                }
            }
            ws()
            guard i < b.count else { return nil }
            if b[i] == UInt8(ascii: ",") { i += 1; continue }
            if b[i] == UInt8(ascii: "}") { break }
            return nil
        }
        guard let decision else { return nil }
        return (decision, message, updates)
    }

    private static func isHex(_ c: UInt8) -> Bool { (c >= 48 && c <= 57) || (c >= 97 && c <= 102) || (c >= 65 && c <= 70) }

    private static func validUTF8(_ s: ArraySlice<UInt8>) -> Bool {
        var it = s.makeIterator()
        var dec = UTF8()
        while true {
            switch dec.decode(&it) {
            case .scalarValue: continue
            case .emptyInput: return true
            case .error: return false
            }
        }
    }
}

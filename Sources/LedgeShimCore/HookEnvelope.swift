import Darwin

/// Hand-assembled ingest bodies (index 3.5). The payload is Claude's own stdin spliced verbatim.
public enum HookEnvelope {
    /// The payload trimmed of surrounding whitespace, or `nil` unless it starts with `{` and ends with `}`.
    public static func validPayload(_ raw: [UInt8]) -> ArraySlice<UInt8>? {
        func isWS(_ b: UInt8) -> Bool { b == 32 || b == 9 || b == 10 || b == 13 }
        var lo = 0, hi = raw.count
        while lo < hi, isWS(raw[lo]) { lo += 1 }
        while hi > lo, isWS(raw[hi - 1]) { hi -= 1 }
        guard hi - lo >= 2, raw[lo] == UInt8(ascii: "{"), raw[hi - 1] == UInt8(ascii: "}") else { return nil }
        return raw[lo..<hi]
    }

    public static func hook(event: String, payload: ArraySlice<UInt8>, claudePid: Int32?, tty: String?,
                            termProgram: String?, tmux: Bool, tsNs: UInt64) -> [UInt8] {
        var out = Array(#"{"v":1,"event":"#.utf8)
        out += jsonString(event)
        out += Array(#","payload":"#.utf8)
        out += payload
        out += Array(#","claudePid":"#.utf8)
        out += Array((claudePid.map { String($0) } ?? "null").utf8)
        out += Array(#","tty":"#.utf8)
        out += tty.map(jsonString) ?? Array("null".utf8)
        out += Array(#","termProgram":"#.utf8)
        out += termProgram.map(jsonString) ?? Array("null".utf8)
        out += Array(#","tmux":"#.utf8)
        out += Array((tmux ? "true" : "false").utf8)
        out += Array(#","ts":"#.utf8)
        out += Array(String(tsNs).utf8)
        out.append(UInt8(ascii: "}"))
        return out
    }

    public static func statusline(payload: ArraySlice<UInt8>, claudePid: Int32?, tty: String?, tsNs: UInt64) -> [UInt8] {
        var out = Array(#"{"v":1,"payload":"#.utf8)
        out += payload
        out += Array(#","claudePid":"#.utf8)
        out += Array((claudePid.map { String($0) } ?? "null").utf8)
        out += Array(#","tty":"#.utf8)
        out += tty.map(jsonString) ?? Array("null".utf8)
        out += Array(#","ts":"#.utf8)
        out += Array(String(tsNs).utf8)
        out.append(UInt8(ascii: "}"))
        return out
    }

    /// Unix nanoseconds now.
    public static func unixNs() -> UInt64 { clock_gettime_nsec_np(CLOCK_REALTIME) }

    static func jsonString(_ s: String) -> [UInt8] {
        var out: [UInt8] = [UInt8(ascii: "\"")]
        let hex = Array("0123456789abcdef".utf8)
        for b in s.utf8 {
            switch b {
            case UInt8(ascii: "\""): out += [92, 34]
            case UInt8(ascii: "\\"): out += [92, 92]
            case 0..<0x20: out += [92, UInt8(ascii: "u"), 48, 48, hex[Int(b >> 4)], hex[Int(b & 15)]]
            default: out.append(b)
            }
        }
        out.append(UInt8(ascii: "\""))
        return out
    }
}

import Darwin
import Foundation
import LedgeProto

/// Hand-assembled ingest bodies (index 3.5). The hook payload is spliced verbatim.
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

    /// Foundation validates the object, but permits trailing commas and collapses duplicate keys.
    /// Require an unambiguous JSON object (no trailing commas, no repeated keys at any depth) before using it.
    static func agentObject(_ bytes: ArraySlice<UInt8>) -> [String: Any]? {
        strictJSON(bytes) as? [String: Any]
    }

    static func strictJSON(_ bytes: ArraySlice<UInt8>) -> Any? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(bytes)) else { return nil }
        let arr = Array(bytes)
        var stack: [Set<String>?] = []
        var lastToken: UInt8 = 0
        var i = 0
        while i < arr.count {
            let byte = arr[i]
            switch byte {
            case 9, 10, 13, 32:
                i += 1
                continue
            case UInt8(ascii: "{"):
                stack.append([])
            case UInt8(ascii: "["):
                stack.append(nil)
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                if lastToken == UInt8(ascii: ",") { return nil }
                guard !stack.isEmpty else { return nil }
                stack.removeLast()
            case UInt8(ascii: "\""):
                var end = i + 1
                var hasEscape = false
                while end < arr.count, arr[end] != UInt8(ascii: "\"") {
                    if arr[end] == UInt8(ascii: "\\") {
                        hasEscape = true
                        end += 2
                    } else {
                        end += 1
                    }
                }
                guard end < arr.count else { return nil }
                var next = end + 1
                while next < arr.count, arr[next] == 9 || arr[next] == 10 || arr[next] == 13 || arr[next] == 32 {
                    next += 1
                }
                if next < arr.count, arr[next] == UInt8(ascii: ":") {
                    guard !stack.isEmpty, var keys = stack[stack.count - 1] else { return nil }
                    let key: String
                    if !hasEscape {
                        key = String(decoding: arr[(i + 1)..<end], as: UTF8.self)
                    } else if let decoded = try? JSONDecoder().decode(String.self, from: Data(arr[i...end])) {
                        key = decoded
                    } else {
                        return nil
                    }
                    stack[stack.count - 1] = nil
                    guard keys.insert(key).inserted else { return nil }
                    stack[stack.count - 1] = keys
                }
                lastToken = UInt8(ascii: "\"")
                i = end + 1
                continue
            default:
                break
            }
            lastToken = byte
            i += 1
        }
        return stack.isEmpty ? object : nil
    }

    public static func hook(event: String, payload: ArraySlice<UInt8>, claudePid: Int32?, tty: String?,
                            termProgram: String?, tmux: Bool, tsNs: UInt64, agent: AgentKind? = nil) -> [UInt8] {
        var out = Array(#"{"v":1,"event":"#.utf8)
        out += jsonString(event)
        if let agent {
            out += Array(#","agent":"#.utf8)
            out += jsonString(agent.rawValue)
        }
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

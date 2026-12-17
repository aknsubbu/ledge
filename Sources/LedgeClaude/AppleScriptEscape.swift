import Foundation
import LedgeCore

/// Escapes a string for embedding inside an AppleScript double-quoted string literal.
/// Order matters: `\` -> `\\` first, then `"` -> `\"`.
public func appleScriptEscape(_ text: String) -> String {
    text
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
}

/// POSIX single-quote shell escaping (`'` -> `'\''`).
public func shellQuote(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// Validates user prompt text before terminal or managed-session injection.
public enum InjectValidator {
    public static let maxBytes = 600
    public static let maxChars = 2000

    public static func validate(_ text: String) throws {
        guard !text.isEmpty else {
            throw LedgeError(code: .badRequest, message: "Prompt cannot be empty")
        }
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if v == 0x0A || v == 0x0D || v == 0x85 || v == 0x2028 || v == 0x2029 {
                throw LedgeError(code: .badRequest, message: "Prompt must be a single line")
            }
            if v < 0x20 || v == 0x7F || (v >= 0x80 && v <= 0x9F) {
                throw LedgeError(code: .badRequest, message: "Prompt contains invalid control characters")
            }
        }
        // Claude Code (and Codex) run a prompt that starts with `!` as a shell command, with no permission request.
        // Compared by scalar, past anything invisible: `!` plus a combining mark is one `Character` that is not "!".
        let lead = text.unicodeScalars.first {
            !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint && $0.properties.generalCategory != .format
        }
        guard lead != "!" else {
            throw LedgeError(code: .badRequest, message: "Prompts cannot start with ! (shell mode)")
        }
        guard text.utf8.count <= maxBytes else {
            throw LedgeError(code: .badRequest, message: "Prompt too long (max 600 bytes)")
        }
        guard text.count <= maxChars else {
            throw LedgeError(code: .badRequest, message: "Prompt too long")
        }
    }
}

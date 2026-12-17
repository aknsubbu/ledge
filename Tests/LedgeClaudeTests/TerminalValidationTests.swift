import Foundation
import Testing
import LedgeCore
@testable import LedgeClaude

@Suite struct AppleScriptEscapeTests {
    /// Reference AppleScript string-literal reader: expects `\"` and `\\`, rejects any unescaped `"` or lone `\`.
    private func parseAppleScriptLiteral(_ escaped: String) -> String? {
        var out = ""
        var i = escaped.startIndex
        while i < escaped.endIndex {
            let ch = escaped[i]
            if ch == "\"" {
                return nil // unescaped quote
            } else if ch == "\\" {
                let next = escaped.index(after: i)
                guard next < escaped.endIndex else { return nil } // lone trailing backslash
                let esc = escaped[next]
                if esc == "\"" || esc == "\\" {
                    out.append(esc)
                } else {
                    return nil // unexpected escape
                }
                i = escaped.index(after: next)
            } else {
                out.append(ch)
                i = escaped.index(after: i)
            }
        }
        return out
    }

    @Test func testFuzzRoundTrip() {
        let alphabet: [Character] = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 \"\\'$`!@#%^&*()_+-=[]{}|;:,./<>?\t\nüöß日本😀🚀")
        var rng = SeededRNG(seed: 0xC5_FEED_2026)
        for _ in 0..<500 {
            let len = rng.int(in: 0..<80)
            var raw = ""
            for _ in 0..<len {
                raw.append(alphabet[rng.int(in: 0..<alphabet.count)])
            }
            let escaped = appleScriptEscape(raw)
            let roundTripped = parseAppleScriptLiteral(escaped)
            #expect(roundTripped == raw)
        }
    }

    @Test func testBackslashBeforeQuoteOrder() {
        #expect(appleScriptEscape(#"a\"b"#) == #"a\\\"b"#)
        #expect(appleScriptEscape(#"\"#) == #"\\"#)
        #expect(appleScriptEscape(#"""#) == #"\""#)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
    func testLiveOsascriptEchoesFuzz() async throws {
        let runner = OsascriptRunner()
        let alphabet: [Character] = Array("abcXYZ019 \"\\'$`!@#%^&*()-_+=[]{}|;:,./<>?üöß日本😀🚀")
        var rng = SeededRNG(seed: 0xC5_11AE)
        for _ in 0..<200 {
            let len = rng.int(in: 1..<50)
            var raw = ""
            for _ in 0..<len {
                raw.append(alphabet[rng.int(in: 0..<alphabet.count)])
            }
            let escaped = appleScriptEscape(raw)
            let out = try await runner.run("return \"\(escaped)\"")
            #expect(out == raw)
        }
    }
}

@Suite struct ShellQuoteTests {
    @Test(arguments: [
        ("simple", "'simple'"),
        ("", "''"),
        ("it's", "'it'\\''s'"),
        ("/Users/me/My Proj/it's", "'/Users/me/My Proj/it'\\''s'"),
        ("$HOME `date` \"hi\"", "'$HOME `date` \"hi\"'"),
    ] as [(String, String)])
    func testShellQuoteTable(input: String, expected: String) {
        #expect(shellQuote(input) == expected)
    }
}

@Suite struct InjectValidatorTests {
    @Test(arguments: [
        "",
        "a\nb",
        "a\rb",
        "a\r\nb",
        "a\u{0085}b",
        "a\u{2028}b",
        "a\u{2029}b",
        "a\tb",
        "a\u{001B}b",
        "a\u{0000}b",
        "a\u{007F}b",
        "a\u{0080}b",
        "a\u{009F}b",
    ])
    func testRejectsInvalidInputs(text: String) {
        #expect(throws: LedgeError.self) {
            try InjectValidator.validate(text)
        }
    }

    @Test func testRejectsOver600Bytes() {
        let exact600 = String(repeating: "a", count: 600)
        #expect(throws: Never.self) {
            try InjectValidator.validate(exact600)
        }

        let over600Ascii = String(repeating: "a", count: 601)
        #expect(throws: LedgeError(code: .badRequest, message: "Prompt too long (max 600 bytes)")) {
            try InjectValidator.validate(over600Ascii)
        }

        // 151 4-byte emoji = 604 UTF-8 bytes (< 600 Characters, > 600 bytes)
        let over600Emoji = String(repeating: "😀", count: 151)
        #expect(throws: LedgeError(code: .badRequest, message: "Prompt too long (max 600 bytes)")) {
            try InjectValidator.validate(over600Emoji)
        }
    }

    @Test func testAcceptsValidUnicodeUpTo600Bytes() throws {
        try InjectValidator.validate("Reply OK. He said \"hi\" \\ $HOME `date` 'single' ü ß 日本 😀")
        let exact150Emoji = String(repeating: "😀", count: 150) // 600 UTF-8 bytes
        try InjectValidator.validate(exact150Emoji)
    }

    @Test func shellModePromptsAreRejected() throws {
        for text in ["!ls", "  !ls", "\u{00A0}!ls", "!\u{0301};id", "!\u{FE0F};id", "!\u{200D};id", "\u{FEFF}!id"] {
            #expect(throws: LedgeError.self) { try InjectValidator.validate(text) }
        }
        try InjectValidator.validate("fix this!")
        try InjectValidator.validate("add a -v flag")
    }
}

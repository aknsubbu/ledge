import Foundation
import Testing
import LedgeProto
@testable import LedgeClaude

@Suite struct ToolSummarizerTests {
    static func obj(_ k: String, _ v: String) -> JSONValue { .object([k: .string(v)]) }

    @Test(arguments: [
        ("Bash", ToolSummarizerTests.obj("command", "ls -la"), "/p", "$ ls -la"),
        ("Bash", ToolSummarizerTests.obj("command", "echo a\n\necho   b"), "/p", "$ echo a echo b"),
        ("Edit", ToolSummarizerTests.obj("file_path", "/p/src/a.swift"), "/p", "Edit src/a.swift"),
        ("Write", ToolSummarizerTests.obj("file_path", "/p/src/a.swift"), "/p", "Write src/a.swift"),
        ("MultiEdit", ToolSummarizerTests.obj("file_path", "/p/src/a.swift"), "/p", "MultiEdit src/a.swift"),
        ("Edit", ToolSummarizerTests.obj("file_path", "/other/a.swift"), "/p", "Edit /other/a.swift"),
        ("Edit", ToolSummarizerTests.obj("file_path", "/pp/a.swift"), "/p", "Edit /pp/a.swift"),
        ("Read", ToolSummarizerTests.obj("file_path", "/p/src/a.swift"), "/p", "Read src/a.swift"),
        ("Grep", ToolSummarizerTests.obj("pattern", "TODO"), "/p", "Grep TODO"),
        ("Glob", ToolSummarizerTests.obj("pattern", "**/*.ts"), "/p", "Glob **/*.ts"),
        ("mcp__x__y", ToolSummarizerTests.obj("a", "b"), "/p", "mcp__x__y"),
        ("Edit", JSONValue.object([:]), "/p", "Edit"),
    ]) func testTable(tool: String, input: JSONValue, cwd: String, expected: String) {
        #expect(ToolSummarizer.summarize(tool: tool, input: input, cwd: cwd).summary == expected)
    }

    @Test func testLongCommandIsExactly160CharsEndingEllipsis() {
        let s = ToolSummarizer.summarize(tool: "Bash", input: Self.obj("command", String(repeating: "x", count: 400)), cwd: "/p")
        #expect(s.summary.count == 160)
        #expect(s.summary.hasSuffix("…"))
    }
    @Test func testDetailIsFullCommandCappedAt2000() {
        let s = ToolSummarizer.summarize(tool: "Bash", input: Self.obj("command", String(repeating: "y", count: 3000)), cwd: "/p")
        #expect(s.detail?.count == 2000)
        #expect(ToolSummarizer.summarize(tool: "Bash", input: Self.obj("command", "ls"), cwd: "/p").detail == "ls")
    }
    @Test func testNilInputIsToolName() {
        #expect(ToolSummarizer.summarize(tool: "Bash", input: nil, cwd: "/p").summary == "Bash")
    }
}

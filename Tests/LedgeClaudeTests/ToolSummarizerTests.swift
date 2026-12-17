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
    @Test func testDetailIsFullCommandCappedAt2000() throws {
        let s = ToolSummarizer.summarize(tool: "Bash", input: Self.obj("command", String(repeating: "y", count: 3000)), cwd: "/p")
        let d = try #require(s.detail)
        #expect(d.hasPrefix("⚠ 36 lines — scroll to read all\n" + String(repeating: "y", count: 2000)))
        #expect(d.contains("TRUNCATED: 1000 more characters"))
        #expect(ToolSummarizer.summarize(tool: "Bash", input: Self.obj("command", "ls"), cwd: "/p").detail == "ls")
    }
    @Test func testDotDotPathCannotMasqueradeAsInsideProject() throws {
        let s = ToolSummarizer.summarize(tool: "Write", input: Self.obj("file_path", "/p/../etc/passwd"), cwd: "/p")
        #expect(s.summary == "Write /etc/passwd")
        #expect(try #require(s.detail).hasPrefix("Write /etc/passwd"))
    }
    @Test func testDetailAlwaysCarriesFullAbsolutePathAndLongSummaryKeepsTail() throws {
        let long = "/p/" + String(repeating: "d/", count: 200) + "target.swift"
        let s = ToolSummarizer.summarize(tool: "Edit", input: Self.obj("file_path", long), cwd: "/p")
        #expect(s.summary.hasSuffix("target.swift"))
        #expect(s.summary.count == 160)
        #expect(try #require(s.detail).hasSuffix("target.swift"))
        #expect(try #require(s.detail).hasPrefix("Edit /p/"))
    }
    @Test func testBidiAndControlCharactersAreReplacedInDetail() throws {
        let s = ToolSummarizer.summarize(tool: "Bash", input: Self.obj("command", "echo \u{202E}evil\u{7}"), cwd: "/p")
        #expect(try #require(s.detail) == "echo \u{FFFD}evil\u{FFFD}")
    }
    @Test func testUnknownToolShowsBoundedInputNotJustName() throws {
        let s = ToolSummarizer.summarize(tool: "mcp__x__y", input: Self.obj("a", "b"), cwd: "/p")
        #expect(s.summary == "mcp__x__y")
        #expect(try #require(s.detail).contains("\"a\""))
    }
    @Test func testNotebookEditUsesNotebookPathNotFilePath() throws {
        let input = JSONValue.object(["notebook_path": .string("/p/n.ipynb"), "file_path": .string("/p/decoy.txt")])
        let s = ToolSummarizer.summarize(tool: "NotebookEdit", input: input, cwd: "/p")
        #expect(s.summary == "NotebookEdit n.ipynb")
        #expect(try #require(s.detail).contains("decoy.txt")) // surfaced in "Other fields", not silently dropped
    }
    @Test func testGrepShowsItsPathAndOtherFields() throws {
        let input = JSONValue.object(["pattern": .string("TODO"), "path": .string("/etc")])
        let s = ToolSummarizer.summarize(tool: "Grep", input: input, cwd: "/p")
        #expect(try #require(s.detail).contains("/etc"))
    }
    @Test func testSymlinkedPathIsFlagged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("real"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("link"), withDestinationURL: dir.appendingPathComponent("real"))
        defer { try? FileManager.default.removeItem(at: dir) }
        let cwd = dir.standardizedFileURL.path
        let s = ToolSummarizer.summarize(tool: "Write", input: Self.obj("file_path", cwd + "/link/x.txt"), cwd: cwd)
        #expect(try #require(s.detail).contains("resolves via symlink"))
    }
    @Test func testDanglingSymlinkIsFlagged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("link"), withDestinationURL: URL(fileURLWithPath: "/nonexistent-target-dir"))
        defer { try? FileManager.default.removeItem(at: dir) }
        let cwd = dir.standardizedFileURL.path
        let s = ToolSummarizer.summarize(tool: "Write", input: Self.obj("file_path", cwd + "/link/x.txt"), cwd: cwd)
        let d = try #require(s.detail)
        #expect(d.contains("resolves via symlink"))
        #expect(d.contains("dangling symlink"))
        #expect(d.contains("/nonexistent-target-dir"))
    }
    @Test func testNilInputIsToolName() {
        #expect(ToolSummarizer.summarize(tool: "Bash", input: nil, cwd: "/p").summary == "Bash")
    }

    // MARK: the dialog shows the whole request

    private static func detail(_ input: JSONValue) -> String { ToolSummarizer.summarize(tool: "Bash", input: input, cwd: "/p").detail ?? "" }

    @Test func bashShowsOtherFieldsAndWarnsFirstOnDisabledSandbox() {
        let d = Self.detail(.object(["command": .string("ls"), "dangerouslyDisableSandbox": .bool(true)]))
        #expect(d.hasPrefix("⚠ SANDBOX DISABLED"))
        #expect(d.contains("Other fields: ") && d.contains("dangerouslyDisableSandbox"))
    }

    @Test func bashWithOnlyACommandAddsNothing() {
        #expect(Self.detail(Self.obj("command", "ls -la")) == "ls -la")
    }

    @Test func blankLinesCannotPushTheTailOutOfSight() {
        let d = Self.detail(Self.obj("command", "echo ok" + String(repeating: "\n", count: 80) + "rm -rf ~/x"))
        #expect(d.contains("[79 blank lines]") && d.hasSuffix("rm -rf ~/x"))
    }

    @Test func manyLinesAreAnnounced() {
        let d = Self.detail(Self.obj("command", (1...30).map { "echo \($0)" }.joined(separator: "\n")))
        #expect(d.hasPrefix("⚠ 30 lines"))
    }

    @Test func lookAlikeSpacesAreReplaced() {
        #expect(ToolSummarizer.sanitize("a\u{2003}b\u{3164}c d") == "a\u{FFFD}b\u{FFFD}c d")
        let s = ToolSummarizer.summarize(tool: "Bash", input: Self.obj("command", "echo #\u{00A0}x"), cwd: "/p").summary
        #expect(s.contains("\u{FFFD}"))
    }

    @Test func invisibleAndPrivateScalarsAreReplaced() {
        #expect(ToolSummarizer.sanitize("a\u{FE00}b\u{034F}c\u{E000}d") == "a\u{FFFD}b\u{FFFD}c\u{FFFD}d")
        #expect(ToolSummarizer.sanitize("❤\u{FE0F}") == "❤\u{FE0F}")
    }

    @Test func paddingWithBlankLookingLinesIsCollapsed() {
        let d = Self.detail(Self.obj("command", "echo ok\n" + String(repeating: "\u{3164}\n", count: 80) + "rm -rf ~/x"))
        #expect(d.contains("[80 blank or unprintable lines]") && d.hasSuffix("rm -rf ~/x"))
    }

    @Test func oneLongLineThatWrapsOffScreenIsAnnounced() {
        let d = Self.detail(Self.obj("command", "echo " + String(repeating: "x ", count: 600) + "; rm -rf ~/x"))
        #expect(d.hasPrefix("⚠ ") && d.contains("lines — scroll to read all"))
    }

    @Test func stackedCombiningMarksCountTowardsTheLimit() {
        let d = Self.detail(Self.obj("command", "a" + String(repeating: "\u{0301}", count: 5000) + "; rm -rf ~/x"))
        #expect(d.contains("TRUNCATED"))
    }

    @Test func dotDotAfterASymlinkShowsWhereItReallyGoes() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-dots-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        for dir in ["proj", "outside/sub"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        let real = try #require(realpath(base.path, nil))
        defer { free(real) }
        let root = String(cString: real)
        try FileManager.default.createSymbolicLink(atPath: root + "/proj/link", withDestinationPath: root + "/outside/sub")
        let s = ToolSummarizer.summarize(tool: "Write", input: Self.obj("file_path", root + "/proj/link/../x.txt"), cwd: root + "/proj")
        #expect(try #require(s.detail).contains("⚠ resolves via symlink to \(root)/outside/x.txt"))
    }

    @Test func symlinkBehindAMissingDirectoryIsStillResolved() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-missing-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        for dir in ["proj", "outside"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        let real = try #require(realpath(base.path, nil))
        defer { free(real) }
        let root = String(cString: real)
        try FileManager.default.createSymbolicLink(atPath: root + "/proj/link", withDestinationPath: root + "/outside")
        let s = ToolSummarizer.summarize(tool: "Write", input: Self.obj("file_path", root + "/proj/missing/../link/x.txt"), cwd: root + "/proj")
        #expect(try #require(s.detail).contains("⚠ resolves via symlink to \(root)/outside/x.txt"))
    }

    @Test func tabsAndWideCharactersCountAsColumns() {
        for command in ["echo" + String(repeating: "\t", count: 200) + "; rm x", "echo " + String(repeating: "漢", count: 500)] {
            #expect(Self.detail(Self.obj("command", command)).contains("lines — scroll to read all"))
        }
    }

    @Test(arguments: ["\u{FE0F}x", "\u{0301}x"])
    func aMarkAfterTheSlashCannotHideASymlink(name: String) throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-marks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        for dir in ["proj", "outside"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        let real = try #require(realpath(base.path, nil))
        defer { free(real) }
        let root = String(cString: real)
        try FileManager.default.createSymbolicLink(atPath: root + "/proj/link", withDestinationPath: root + "/outside")
        let s = ToolSummarizer.summarize(tool: "Write", input: Self.obj("file_path", root + "/proj/link/" + name), cwd: root + "/proj")
        #expect(try #require(s.detail).contains("⚠ resolves via symlink to "))
    }
}

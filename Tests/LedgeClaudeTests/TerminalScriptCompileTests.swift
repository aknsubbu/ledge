import Foundation
import Testing
@testable import LedgeClaude

/// The other tests treat these scripts as text, so compile them for real. Compiling sends nothing to Terminal.
@Suite struct TerminalScriptCompileTests {
    @Test func terminalScriptsCompile() throws {
        let tty = "/dev/ttys001"
        let sources = [
            try TerminalAppDriver.injectScript(tty: tty, text: #"say "hi" \ and 'bye' — ünïcode"#),
            try TerminalAppDriver.injectScript(tty: tty, text: ""),
            try TerminalAppDriver.interruptScript(tty: tty),
            try TerminalAppDriver.focusScript(tty: tty),
            try TerminalAppDriver.openScript(dir: #"/tmp/a dir's "quoted" name"#),
        ]
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-\(UUID().uuidString).scpt")
        defer { try? FileManager.default.removeItem(at: output) }
        for source in sources {
            let compiler = Process()
            compiler.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
            compiler.arguments = ["-o", output.path, "-e", source]
            let errors = Pipe()
            compiler.standardError = errors
            try compiler.run()
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            compiler.waitUntilExit()
            #expect(compiler.terminationStatus == 0, "\(message)\n\(source)")
        }
    }
}

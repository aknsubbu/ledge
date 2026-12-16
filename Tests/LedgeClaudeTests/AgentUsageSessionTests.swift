import Darwin
import Foundation
import Testing
@testable import LedgeClaude

@Suite struct AgentUsageSessionTests {
    @Test(.timeLimit(.minutes(1))) func spawnedChildDoesNotInheritExtraDescriptors() async throws {
        let dir = try makeTempDir("stdio-cloexec")
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcFd = Darwin.open("/dev/null", O_RDONLY)
        try #require(srcFd >= 0)
        defer { Darwin.close(srcFd) }

        // Picked and claimed in one step. Checking for a free number and then `dup2`ing onto it could overwrite, and
        // later close, a descriptor another test had opened in between.
        let highFd = fcntl(srcFd, F_DUPFD, 40)
        try #require(highFd >= 40)
        defer { Darwin.close(highFd) }
        #expect((fcntl(highFd, F_GETFD) & FD_CLOEXEC) == 0)

        let exe = dir.appendingPathComponent("check-fd.sh").path
        let script = """
        #!/bin/sh
        if [ -e "/dev/fd/\(highFd)" ]; then
            echo "open"
        else
            echo "closed"
        fi
        """
        try Data(script.utf8).write(to: URL(fileURLWithPath: exe))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe)

        let out = try await AgentStdioSession.run(executable: exe, arguments: [], timeout: 2) { session in
            await collectStdout(from: session)
        }
        let text = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(text == "closed")
    }

    @Test(.timeLimit(.minutes(1))) func writeLargerThanPipeBufferFailsImmediatelyInsteadOfBlocking() async throws {
        let dir = try makeTempDir("stdio-nonblock-write")
        defer { try? FileManager.default.removeItem(at: dir) }

        let exe = dir.appendingPathComponent("ignore-stdin.sh").path
        let script = """
        #!/bin/sh
        exec sleep 3
        """
        try Data(script.utf8).write(to: URL(fileURLWithPath: exe))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe)

        let payload = Data(repeating: 0x41, count: 256 * 1024)
        var caught: AgentUsageError?
        do {
            _ = try await AgentStdioSession.run(executable: exe, arguments: [], timeout: 1.5) { session in
                try session.write(payload)
            }
        } catch let error as AgentUsageError {
            caught = error
        }
        guard case .failed = caught else {
            Issue.record("expected failed write error on full pipe, got \(String(describing: caught))")
            return
        }
    }
}

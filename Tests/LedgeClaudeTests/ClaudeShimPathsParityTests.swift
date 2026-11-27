import Foundation
import Darwin
import Testing
import LedgeCore

/// The shims (LedgeShimCore) mirror `Paths` by hand. LedgeClaudeTests cannot link LedgeShimCore (Package.swift is frozen),
/// so parity is checked black-box: the built shim binaries must find the files `Paths` says they are at.
@Suite struct ShimPathsParityTests {
    static func binary(_ name: String) -> String {
        if let d = ProcessInfo.processInfo.environment["LEDGE_SHIM_BIN_DIR"], !d.isEmpty { return d + "/" + name }
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        return url.appendingPathComponent(".build/debug/\(name)").path
    }
    static func run(_ name: String, args: [String], home: String, stdin: Data) throws -> Data {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary(name))
        p.arguments = args
        p.environment = ["LEDGE_HOME": home, "PATH": "/usr/bin:/bin"]
        let inp = Pipe(), out = Pipe()
        p.standardInput = inp; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        try p.run()
        inp.fileHandleForWriting.write(stdin); try inp.fileHandleForWriting.close()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return data
    }

    @Test func testHookShimConnectsToPathsIngestSocket() throws {
        let home = try makeTempDir("pp").path
        let paths = Paths.fromEnvironment(["LEDGE_HOME": home])
        try FileManager.default.createDirectory(at: paths.run, withIntermediateDirectories: true)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        let path = paths.ingestSocket.path
        #expect(path.utf8.count < 104)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: Array(path.utf8) + [0]) }
        let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        #expect(rc == 0)
        #expect(listen(fd, 4) == 0)
        _ = try Self.run("ledge-hook", args: ["SessionStart"], home: home, stdin: Data(#"{"session_id":"x","hook_event_name":"SessionStart"}"#.utf8))
        let flags = fcntl(fd, F_GETFL); _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let conn = accept(fd, nil, nil)
        #expect(conn >= 0, "shim did not connect to Paths.ingestSocket")
        if conn >= 0 { close(conn) }
    }

    @Test func testStatuslineShimReadsPathsOriginalStatusline() throws {
        let home = try makeTempDir("pp").path
        let paths = Paths.fromEnvironment(["LEDGE_HOME": home])
        try FileManager.default.createDirectory(at: paths.dotLedge, withIntermediateDirectories: true)
        try Data(#"{"type":"command","command":"printf parity"}"#.utf8).write(to: paths.originalStatusline)
        let out = try Self.run("ledge-statusline", args: [], home: home, stdin: Data("{}".utf8))
        #expect(String(decoding: out, as: UTF8.self) == "parity")
    }
}

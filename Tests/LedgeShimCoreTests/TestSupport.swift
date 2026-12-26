import Foundation
import Darwin

/// Short temp dir (`sun_path` is 104 bytes; the session scratchpad is far too long). One per test.
final class TempDir: @unchecked Sendable {
    let path: String
    init() {
        var template = Array("/tmp/lc1.XXXXXX".utf8CString)
        let p = mkdtemp(&template)!
        path = String(cString: p)
    }
    var socketPath: String { path + "/run/ingest.sock" }
    var originalStatusline: String { path + "/dot/original-statusline.json" }
    func writeOriginalStatusline(_ object: [String: Any]) throws {
        try FileManager.default.createDirectory(atPath: path + "/dot", withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: object)
        try data.write(to: URL(fileURLWithPath: originalStatusline))
    }
    func writeOriginalStatuslineRaw(_ text: String) throws {
        try FileManager.default.createDirectory(atPath: path + "/dot", withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: originalStatusline))
    }
    func cleanup() { try? FileManager.default.removeItem(atPath: path) }
}

/// `<root>/.build/debug/<name>` found from this file's path (override: `LEDGE_SHIM_BIN_DIR`).
enum ShimBinary {
    static let root: String = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        return url.path
    }()
    static func path(_ name: String) -> String {
        if let dir = ProcessInfo.processInfo.environment["LEDGE_SHIM_BIN_DIR"], !dir.isEmpty { return dir + "/" + name }
        return root + "/.build/debug/" + name
    }
    static func fixture(_ rel: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: root + "/contracts/fixtures/" + rel))
    }
}

/// A shim that has not waited for anything is done well within this, even on a busy machine, where starting the
/// program alone can take a quarter of a second. The real latency budgets are measured by `scripts/perf.sh`.
let promptExit: TimeInterval = 1.5

struct ShimResult {
    var status: Int32
    var stdout: Data
    var stderr: Data
    var elapsed: TimeInterval
}

enum ShimProcess {
    /// Environment for black-box runs: nothing inherited from the real environment except a minimal PATH.
    static func env(home: TempDir, extra: [String: String] = [:]) -> [String: String] {
        var e = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": home.path, "LEDGE_HOME": home.path]
        for (k, v) in extra { e[k] = v }
        return e
    }

    /// Starts the shim; stdin is fed on a background queue so large inputs cannot deadlock the harness.
    static func start(_ name: String, args: [String] = [], env: [String: String], stdin: Data?, stdinHandle: FileHandle? = nil) throws -> (Process, Pipe, Pipe) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ShimBinary.path(name))
        p.arguments = args
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        if let stdinHandle {
            p.standardInput = stdinHandle
            try p.run()
            return (p, out, err)
        }
        let inp = Pipe()
        p.standardInput = inp
        try p.run()
        DispatchQueue.global().async {
            if let stdin { try? inp.fileHandleForWriting.write(contentsOf: stdin) }
            try? inp.fileHandleForWriting.close()
        }
        return (p, out, err)
    }

    /// macOS checks a freshly built program the first time it runs (100–200 ms, more on a busy Mac).
    /// Each shim runs once before anything is timed, so the bounds measure the shim and not that check.
    private static let warmedUp: Void = {
        for name in ["ledge-hook", "ledge-statusline"] {
            let home = TempDir()
            defer { home.cleanup() }
            if let (p, _, _) = try? start(name, env: env(home: home), stdin: nil) { p.waitUntilExit() }
        }
    }()

    static func run(_ name: String, args: [String] = [], env: [String: String], stdin: Data? = nil, stdinHandle: FileHandle? = nil) throws -> ShimResult {
        _ = warmedUp
        let t0 = DispatchTime.now().uptimeNanoseconds
        let (p, out, err) = try start(name, args: args, env: env, stdin: stdin, stdinHandle: stdinHandle)
        var errData = Data()
        let errDone = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); errDone.signal() }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        errDone.wait()
        let t1 = DispatchTime.now().uptimeNanoseconds
        return ShimResult(status: p.terminationStatus, stdout: outData, stderr: errData, elapsed: Double(t1 - t0) / 1e9)
    }
}

// MARK: - Fake ingest server

enum FakeMode {
    case reply204
    case reply(status: Int, body: String, delay: TimeInterval)
    case silent                       // accepts, reads the request, never answers
    case closeAfterRequest
    case drip(interval: TimeInterval) // answers one byte at a time
    case stale                        // bound then closed, socket file left behind
    case missing                      // no socket at all
}

final class FakeIngestServer: @unchecked Sendable {
    struct Request {
        var path: String
        var body: Data
        var receivedAt: UInt64          // monotonic ns
    }
    let socketPath: String
    let mode: FakeMode
    private var listenFD: Int32 = -1
    private let lock = NSLock()
    private var _requests: [Request] = []
    private var _closedAt: [UInt64] = []
    private var _eofBeforeReply = false
    private var stopped = false

    init(socketPath: String, mode: FakeMode) { self.socketPath = socketPath; self.mode = mode }

    var requests: [Request] { lock.withLock { _requests } }
    var closedAt: [UInt64] { lock.withLock { _closedAt } }
    /// True when, just before replying, the server saw EOF from the client (half-close or early exit).
    var eofBeforeReply: Bool { lock.withLock { _eofBeforeReply } }

    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

    func start() throws {
        if case .missing = mode { return }
        try FileManager.default.createDirectory(atPath: (socketPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        unlink(socketPath)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        precondition(bytes.count < 104, "socket path too long for sun_path")
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in for (i, b) in bytes.enumerated() { buf[i] = b } }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        precondition(rc == 0, "bind failed: \(errno)")
        if case .stale = mode { Darwin.close(fd); return }   // inode stays, nobody listens
        listen(fd, 16)
        listenFD = fd
        Thread.detachNewThread { [self] in acceptLoop(fd) }
    }

    func stop() {
        lock.withLock { stopped = true }
        if listenFD >= 0 { Darwin.close(listenFD); listenFD = -1 }
        unlink(socketPath)
    }

    func waitForRequests(_ n: Int, timeout: TimeInterval = 3) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if requests.count >= n { return true }; usleep(2_000) }
        return requests.count >= n
    }
    func waitForClose(_ n: Int = 1, timeout: TimeInterval = 3) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if closedAt.count >= n { return true }; usleep(2_000) }
        return closedAt.count >= n
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    private func acceptLoop(_ fd: Int32) {
        while !isStopped {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&p, 1, 50) <= 0 { continue }
            let c = accept(fd, nil, nil)
            if c < 0 { continue }
            var on: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            Thread.detachNewThread { [self] in handle(c) }
        }
    }

    private func readRequest(_ c: Int32) -> Request? {
        var buf = [UInt8]()
        var tmp = [UInt8](repeating: 0, count: 65536)
        var headerEnd: Int?
        var contentLength = 0
        while true {
            if headerEnd == nil, let r = Self.find(buf, [13, 10, 13, 10]) {
                headerEnd = r + 4
                let head = String(decoding: buf[0..<r], as: UTF8.self)
                for line in head.components(separatedBy: "\r\n") where line.lowercased().hasPrefix("content-length:") {
                    contentLength = Int(line.dropFirst(15).trimmingCharacters(in: .whitespaces)) ?? 0
                }
            }
            if let he = headerEnd, buf.count - he >= contentLength {
                let head = String(decoding: buf[0..<(he - 4)], as: UTF8.self)
                let parts = head.split(separator: " ")
                let path = parts.count > 1 ? String(parts[1]) : ""
                return Request(path: path, body: Data(buf[he..<(he + contentLength)]), receivedAt: Self.now())
            }
            var p = pollfd(fd: c, events: Int16(POLLIN), revents: 0)
            if poll(&p, 1, 3000) <= 0 { return nil }
            let n = read(c, &tmp, tmp.count)
            if n <= 0 { return nil }
            buf.append(contentsOf: tmp[0..<n])
        }
    }

    static func find(_ hay: [UInt8], _ needle: [UInt8]) -> Int? {
        guard hay.count >= needle.count else { return nil }
        for i in 0...(hay.count - needle.count) where Array(hay[i..<(i + needle.count)]) == needle { return i }
        return nil
    }

    private func peerClosed(_ c: Int32) -> Bool {
        var b: UInt8 = 0
        return recv(c, &b, 1, MSG_PEEK | MSG_DONTWAIT) == 0
    }

    @discardableResult
    private func send(_ c: Int32, _ s: String) -> Bool {
        let bytes = Array(s.utf8)
        var off = 0
        while off < bytes.count {
            let n = bytes.withUnsafeBytes { Darwin.send(c, $0.baseAddress! + off, bytes.count - off, 0) }
            if n <= 0 { return false }
            off += n
        }
        return true
    }

    private func awaitPeerClose(_ c: Int32, maxSeconds: TimeInterval) {
        let end = Date().addingTimeInterval(maxSeconds)
        while Date() < end {
            var p = pollfd(fd: c, events: Int16(POLLIN), revents: 0)
            if poll(&p, 1, 20) > 0 {
                var b = [UInt8](repeating: 0, count: 256)
                let n = read(c, &b, b.count)
                if n <= 0 { lock.withLock { _closedAt.append(Self.now()) }; return }
            }
        }
    }

    private func handle(_ c: Int32) {
        defer { Darwin.close(c) }
        guard let req = readRequest(c) else { return }
        lock.withLock { _requests.append(req) }
        switch mode {
        case .reply204:
            send(c, "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n")
        case let .reply(status, body, delay):
            usleep(UInt32(delay * 1_000_000))
            if peerClosed(c) { lock.withLock { _eofBeforeReply = true } }
            if status == 204 {
                send(c, "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n")
            } else {
                send(c, "HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)")
            }
        case .silent:
            awaitPeerClose(c, maxSeconds: 3)
        case let .drip(interval):
            // Padded so the whole reply takes seconds to arrive, far longer than any limit a test allows.
            let reply = Array("HTTP/1.1 204 No Content\r\nX-Pad: \(String(repeating: "a", count: 200))\r\nConnection: close\r\n\r\n".utf8)
            for b in reply {
                var byte = b
                if Darwin.send(c, &byte, 1, 0) <= 0 { lock.withLock { _closedAt.append(Self.now()) }; return }
                usleep(UInt32(interval * 1_000_000))
                if peerClosed(c) { lock.withLock { _closedAt.append(Self.now()) }; return }
            }
        case .closeAfterRequest, .stale, .missing:
            break
        }
    }
}

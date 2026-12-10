import Foundation
import Darwin

/// Minimal blocking HTTP/1.1 client over TCP (127.0.0.1 only) or a Unix socket. Needed because URLSession
/// normalises paths, cannot set `Host`, cannot speak UDS and cannot close a connection mid-hold.
final class RawConnection: @unchecked Sendable {
    let fd: Int32
    private let closeLock = NSLock()
    private var isClosed = false
    init(fd: Int32) {
        self.fd = fd
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }
    deinit { close() }

    static func tcp(port: Int) throws -> RawConnection {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if rc != 0 { let e = errno; Darwin.close(fd); throw POSIXError(POSIXErrorCode(rawValue: e) ?? .EIO) }
        return RawConnection(fd: fd)
    }

    static func unix(path: String) throws -> RawConnection {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        precondition(bytes.count < MemoryLayout.size(ofValue: addr.sun_path))
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
        }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if rc != 0 { let e = errno; Darwin.close(fd); throw POSIXError(POSIXErrorCode(rawValue: e) ?? .EIO) }
        return RawConnection(fd: fd)
    }

    /// Returns false when the peer is gone (EPIPE/ECONNRESET).
    @discardableResult
    func send(_ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = Darwin.send(fd, raw.baseAddress! + off, raw.count - off, 0)
                if n <= 0 { return false }
                off += n
            }
            return true
        }
    }

    /// Reads until EOF or `timeout`. `timedOut` is true when the deadline fired first.
    func readAll(timeout: TimeInterval) async -> (data: Data, timedOut: Bool) { await blocking { self.readAllSync(timeout: timeout) } }
    private func readAllSync(timeout: TimeInterval) -> (data: Data, timedOut: Bool) {
        var out = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            switch readChunk(until: deadline) {
            case .data(let d): out.append(d)
            case .eof: return (out, false)
            case .timeout: return (out, true)
            }
        }
    }

    /// Accumulates text until `marker` appears; returns nil on EOF/timeout (partial text in `lastText`).
    func read(until marker: String, timeout: TimeInterval) async -> String? { await blocking { self.readSync(until: marker, timeout: timeout) } }
    private func readSync(until marker: String, timeout: TimeInterval) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while !text.contains(marker) {
            switch readChunk(until: deadline) {
            case .data(let d): text += String(decoding: d, as: UTF8.self)
            case .eof, .timeout: return nil
            }
        }
        return text
    }
    private(set) var text = ""

    /// True when the peer closed the connection within `timeout` (reads EOF or reset), ignoring leftover bytes.
    func waitForClose(timeout: TimeInterval) async -> Bool { await blocking { self.waitForCloseSync(timeout: timeout) } }
    private func waitForCloseSync(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            switch readChunk(until: deadline) {
            case .data: continue
            case .eof: return true
            case .timeout: return false
            }
        }
    }

    enum Chunk { case data(Data), eof, timeout }
    private func readChunk(until deadline: Date) -> Chunk {
        let remaining = deadline.timeIntervalSinceNow
        if remaining <= 0 { return .timeout }
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let rc = poll(&p, 1, Int32(min(remaining * 1000, 1000)))
        if rc == 0 { return readChunk(until: deadline) }
        if rc < 0 { return .eof }
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = recv(fd, &buf, buf.count, 0)
        if n > 0 { return .data(Data(buf[0..<n])) }
        return .eof
    }

    /// Closes once. The system reuses the number at once, so a second close would hit someone else's socket.
    func close() {
        closeLock.lock(); defer { closeLock.unlock() }
        guard !isClosed, fd >= 0 else { return }
        isClosed = true
        Darwin.close(fd)
    }
}

struct HTTPReply {
    var status: Int
    var headers: [String: String]
    var body: Data
    var text: String { String(decoding: body, as: UTF8.self) }
    var json: [String: Any]? { (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] }
}

func buildRequest(method: String, path: String, host: String, headers: [String: String], bodyLength: Int?) -> Data {
    var head = "\(method) \(path) HTTP/1.1\r\nHost: \(host)\r\nConnection: close\r\n"
    for (k, v) in headers { head += "\(k): \(v)\r\n" }
    if let bodyLength { head += "Content-Length: \(bodyLength)\r\n" }
    head += "\r\n"
    return Data(head.utf8)
}

func parseReply(_ raw: Data) -> HTTPReply? {
    guard let sep = raw.range(of: Data("\r\n\r\n".utf8)) else { return nil }
    let head = String(decoding: raw[raw.startIndex..<sep.lowerBound], as: UTF8.self)
    var body = Data(raw[sep.upperBound...])
    var lines = head.components(separatedBy: "\r\n")
    let statusLine = lines.removeFirst().split(separator: " ")
    guard statusLine.count >= 2, let status = Int(statusLine[1]) else { return nil }
    var headers: [String: String] = [:]
    for l in lines {
        guard let i = l.firstIndex(of: ":") else { continue }
        headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
    }
    if headers["transfer-encoding"]?.lowercased() == "chunked" { body = dechunk(body) }
    return HTTPReply(status: status, headers: headers, body: body)
}

private func dechunk(_ data: Data) -> Data {
    var out = Data(), rest = data
    while let crlf = rest.range(of: Data("\r\n".utf8)) {
        let sizeStr = String(decoding: rest[rest.startIndex..<crlf.lowerBound], as: UTF8.self)
        guard let size = Int(sizeStr.trimmingCharacters(in: .whitespaces), radix: 16), size > 0 else { break }
        let start = crlf.upperBound
        guard rest.count - (start - rest.startIndex) >= size else { break }
        out.append(rest[start..<start + size])
        rest = Data(rest[(start + size)...].dropFirst(2))
    }
    return out
}

/// One request, one connection. The request is written on a background thread while the reply is read,
/// so an early reply (413) is seen even if the server closes before the whole body is sent.
func httpRequest(
    port: Int, method: String = "GET", path: String, host: String? = nil,
    headers: [String: String] = [:], body: Data? = nil, timeout: TimeInterval = 10
) async throws -> HTTPReply {
    let conn = try RawConnection.tcp(port: port)
    return try await exchange(conn, method: method, path: path, host: host ?? "127.0.0.1:\(port)", headers: headers, body: body, timeout: timeout)
}

func exchange(
    _ conn: RawConnection, method: String, path: String, host: String,
    headers: [String: String], body: Data?, timeout: TimeInterval
) async throws -> HTTPReply {
    let head = buildRequest(method: method, path: path, host: host, headers: headers, bodyLength: body?.count)
    DispatchQueue.global().async {
        conn.send(head)
        if let body { conn.send(body) }
    }
    let (raw, _) = await conn.readAll(timeout: timeout)
    guard let reply = parseReply(raw) else { throw POSIXError(.EBADMSG) }
    return reply
}

/// Starts a request and returns the open connection (for SSE and held requests).
func openRequest(
    port: Int, method: String = "GET", path: String, host: String? = nil, headers: [String: String] = [:]
) throws -> RawConnection {
    let conn = try RawConnection.tcp(port: port)
    conn.send(buildRequest(method: method, path: path, host: host ?? "127.0.0.1:\(port)", headers: headers, bodyLength: nil))
    return conn
}

func eventually(timeout: TimeInterval = 5, _ cond: @escaping () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await cond() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await cond()
}

/// Blocking socket reads must not run on the Swift concurrency pool: the server handlers share it, and a
/// pool full of blocked test threads would starve them.
func blocking<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { cont in
        DispatchQueue.global().async { cont.resume(returning: work()) }
    }
}

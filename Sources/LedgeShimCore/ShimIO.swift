import Darwin

public struct IngestReply: Equatable, Sendable {
    public var status: Int
    public var body: [UInt8]
    public init(status: Int, body: [UInt8]) { self.status = status; self.body = body }
}

enum HTTPReplyState: Equatable {
    case incomplete
    case complete(IngestReply)
    case invalid
}

private let crlf2: [UInt8] = [13, 10, 13, 10]

func indexOf(_ hay: [UInt8], _ needle: [UInt8], from: Int = 0) -> Int? {
    guard needle.count > 0, hay.count >= needle.count, from <= hay.count - needle.count else { return nil }
    var i = from
    let last = hay.count - needle.count
    while i <= last {
        if hay[i] == needle[0] {
            var j = 1
            while j < needle.count && hay[i + j] == needle[j] { j += 1 }
            if j == needle.count { return i }
        }
        i += 1
    }
    return nil
}

private func asciiLower(_ b: UInt8) -> UInt8 { (b >= 65 && b <= 90) ? b + 32 : b }

/// Value of header `name` (lowercase) in the raw header block, trimmed.
private func headerValue(_ head: ArraySlice<UInt8>, _ name: String) -> String? {
    let key = Array(name.utf8)
    var lineStart = head.startIndex
    while lineStart < head.endIndex {
        var lineEnd = lineStart
        while lineEnd < head.endIndex && head[lineEnd] != 10 { lineEnd += 1 }
        let line = head[lineStart..<lineEnd]
        if line.count > key.count + 1, line[lineStart + key.count] == UInt8(ascii: ":") {
            var match = true
            for (i, k) in key.enumerated() where asciiLower(line[lineStart + i]) != k { match = false; break }
            if match {
                var v = Array(line[(lineStart + key.count + 1)...])
                while let l = v.last, l == 13 || l == 32 || l == 9 { v.removeLast() }
                while let f = v.first, f == 32 || f == 9 { v.removeFirst() }
                return String(decoding: v, as: UTF8.self)
            }
        }
        lineStart = lineEnd + 1
    }
    return nil
}

private func parseChunked(_ bytes: ArraySlice<UInt8>) -> [UInt8]? {
    let buf = Array(bytes)
    var out = [UInt8]()
    var i = 0
    while true {
        guard let eol = indexOf(buf, [13, 10], from: i) else { return nil }
        var size = 0
        for b in buf[i..<eol] {
            if b == UInt8(ascii: ";") { break }
            switch b {
            case 48...57: size = size * 16 + Int(b - 48)
            case 97...102: size = size * 16 + Int(b - 87)
            case 65...70: size = size * 16 + Int(b - 55)
            default: return nil
            }
            if size > 1 << 24 { return nil }
        }
        i = eol + 2
        if size == 0 { return out }          // trailers, if any, are ignored
        guard buf.count >= i + size + 2 else { return nil }
        out.append(contentsOf: buf[i..<(i + size)])
        i += size + 2
    }
}

/// Pure parser over whatever has been read so far. `eof` = the server closed the connection.
func parseHTTPReply(_ buf: [UInt8], eof: Bool) -> HTTPReplyState {
    guard let he = indexOf(buf, crlf2) else { return eof ? .invalid : .incomplete }
    let head = buf[0..<he]
    // status line: "HTTP/1.1 204 No Content"
    var lineEnd = 0
    while lineEnd < head.count && head[lineEnd] != 13 { lineEnd += 1 }
    let parts = String(decoding: head[0..<lineEnd], as: UTF8.self).split(separator: " ")
    guard parts.count >= 2, parts[0].hasPrefix("HTTP/"), let status = Int(parts[1]) else { return .invalid }
    let bodyStart = he + 4
    if status == 204 || status == 304 || (100..<200).contains(status) {
        return .complete(IngestReply(status: status, body: []))
    }
    if let te = headerValue(head, "transfer-encoding"), te.lowercased().contains("chunked") {
        if let body = parseChunked(buf[bodyStart...]) { return .complete(IngestReply(status: status, body: body)) }
        return eof ? .invalid : .incomplete
    }
    if let cl = headerValue(head, "content-length") {
        guard let n = Int(cl), n >= 0, n <= 1 << 20 else { return .invalid }
        if buf.count - bodyStart >= n { return .complete(IngestReply(status: status, body: Array(buf[bodyStart..<(bodyStart + n)]))) }
        return eof ? .invalid : .incomplete
    }
    return eof ? .complete(IngestReply(status: status, body: Array(buf[bodyStart...]))) : .incomplete
}

/// HTTP/1.1 over a Unix socket, Darwin only. S5 rules: never `shutdown(SHUT_WR)`, always read the reply,
/// `SO_NOSIGPIPE`, ONE overall deadline across connect + write + read.
public enum UDSClient {
    /// - Parameters:
    ///   - overall: the single deadline for the whole exchange.
    ///   - connectCap: connect + write may use at most this long from now (a missing/stale socket returns in < 10 ms anyway).
    ///   - replyWait: non-decision events wait at most this long for the reply after the request is written;
    ///     `nil` (PermissionRequest) waits until `overall`.
    /// - Returns: the reply, or `nil` for every failure (the caller fails open).
    public static func post(socketPath: String, urlPath: String, body: [UInt8], overall: Deadline,
                            connectCap: Double = 0.150, replyWait: Double?) -> IngestReply? {
        let writeDeadline = overall.earlier(.after(connectCap))
        guard let fd = connect(path: socketPath, deadline: writeDeadline) else { return nil }
        defer { close(fd) }

        var request = Array("POST \(urlPath) HTTP/1.1\r\nHost: ledge\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        request.append(contentsOf: body)
        guard writeAll(fd, request, deadline: writeDeadline) else { return nil }

        var readDeadline = overall
        if let w = replyWait { readDeadline = overall.earlier(.after(w)) }
        return readReply(fd, deadline: readDeadline)
    }

    static func connect(path: String, deadline: Deadline) -> Int32? {
        var addr = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in for (i, b) in bytes.enumerated() { buf[i] = b } }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if rc == 0 { return fd }
        if errno == EINPROGRESS, case .ready = waitFor(fd: fd, events: Int16(POLLOUT), deadline: deadline) {
            var err: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            if getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len) == 0, err == 0 { return fd }
        }
        close(fd)
        return nil
    }

    static func writeAll(_ fd: Int32, _ bytes: [UInt8], deadline: Deadline) -> Bool {
        var off = 0
        while off < bytes.count {
            let n = bytes.withUnsafeBytes { send(fd, $0.baseAddress! + off, bytes.count - off, 0) }
            if n > 0 { off += n; continue }
            if n < 0, errno == EINTR { continue }
            if n < 0, errno == EAGAIN {
                guard case .ready = waitFor(fd: fd, events: Int16(POLLOUT), deadline: deadline) else { return false }
                continue
            }
            return false
        }
        return true
    }

    static func readReply(_ fd: Int32, deadline: Deadline) -> IngestReply? {
        var buf = [UInt8]()
        var tmp = [UInt8](repeating: 0, count: 4096)
        while true {
            switch parseHTTPReply(buf, eof: false) {
            case .complete(let r): return r
            case .invalid: return nil
            case .incomplete: break
            }
            if buf.count > 1 << 20 { return nil }
            guard case .ready = waitFor(fd: fd, events: Int16(POLLIN), deadline: deadline) else { return nil }
            let n = read(fd, &tmp, tmp.count)
            if n > 0 { buf.append(contentsOf: tmp[0..<n]); continue }
            if n < 0, errno == EAGAIN || errno == EINTR { continue }
            if n == 0, case .complete(let r) = parseHTTPReply(buf, eof: true) { return r }
            return nil
        }
    }
}

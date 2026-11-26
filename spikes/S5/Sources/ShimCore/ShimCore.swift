// Raw-POSIX shim primitives. Darwin only: no Foundation, no JSONSerialization.
import Darwin

nonisolated(unsafe) public var shimNoWait = false  // fire-and-forget: return right after send (non-decision events)
nonisolated(unsafe) public var useRcvPoll = false   // false: SO_RCVTIMEO (plan); true: poll() before recv

public func nowNs() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }

public func readAllStdin(limit: Int = 1 << 20) -> [UInt8] {
    var out = [UInt8](); var buf = [UInt8](repeating: 0, count: 16384)
    if isatty(0) != 0 { return out }
    while out.count < limit {
        let n = read(0, &buf, buf.count)
        if n <= 0 { break }
        out.append(contentsOf: buf[0..<n])
    }
    return out
}

/// Walk parent chain with proc_pidinfo/proc_pidpath until basename "claude" (or max 8 hops). Returns (pid, hops).
public func ancestry(match: String = "claude") -> (pid: Int32?, hops: Int) {
    var pid = getppid(); var hops = 0
    var pathBuf = [CChar](repeating: 0, count: 4096)
    while pid > 1 && hops < 8 {
        hops += 1
        let n = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
        if n > 0 {
            let path = String(cString: pathBuf)
            if path.split(separator: "/").last.map(String.init) == match { return (pid, hops) }
        }
        var info = proc_bsdshortinfo()
        let r = proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdshortinfo>.size))
        if r <= 0 { break }
        pid = Int32(info.pbsi_ppid)
    }
    return (nil, hops)
}

/// Spawn `ps -o tty= -p <pid>` with posix_spawn, capture stdout.
public func psTty(pid: Int32) -> String {
    var fds: [Int32] = [0, 0]
    if pipe(&fds) != 0 { return "" }
    var fa: posix_spawn_file_actions_t? = nil
    posix_spawn_file_actions_init(&fa)
    posix_spawn_file_actions_adddup2(&fa, fds[1], 1)
    posix_spawn_file_actions_addclose(&fa, fds[0])
    posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0)
    var child: pid_t = 0
    let args = ["/bin/ps", "-o", "tty=", "-p", String(pid)]
    var cargs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
    let rc = posix_spawn(&child, "/bin/ps", &fa, nil, &cargs, environ)
    for p in cargs { free(p) }
    posix_spawn_file_actions_destroy(&fa)
    close(fds[1])
    var out = [UInt8](); var buf = [UInt8](repeating: 0, count: 64)
    if rc == 0 {
        while true { let n = read(fds[0], &buf, buf.count); if n <= 0 { break }; out.append(contentsOf: buf[0..<n]) }
        var st: Int32 = 0; waitpid(child, &st, 0)
    }
    close(fds[0])
    return String(decoding: out, as: UTF8.self).filter { !$0.isWhitespace }
}

public struct PostResult {
    public var status: Int = -1          // HTTP status, -1 = no valid response
    public var body: [UInt8] = []
    public var error: String = ""        // "" on success, else short reason
    public var innerNs: UInt64 = 0       // connect+write+read
}

private func remainingMs(_ deadline: UInt64) -> Int {
    let n = nowNs(); return n >= deadline ? 0 : Int((deadline - n) / 1_000_000) + 1
}
private func setTimeout(_ fd: Int32, _ opt: Int32, _ ms: Int) {
    var tv = timeval(tv_sec: ms / 1000, tv_usec: Int32((ms % 1000) * 1000))
    if ms <= 0 { tv = timeval(tv_sec: 0, tv_usec: 1) }
    setsockopt(fd, SOL_SOCKET, opt, &tv, socklen_t(MemoryLayout<timeval>.size))
}

/// Hand-written HTTP/1.1 POST over AF_UNIX with an overall deadline (SO_RCVTIMEO/SO_SNDTIMEO re-armed per call).
/// Never half-closes the socket (a half-close is indistinguishable from "client gone" to the server wrapper).
public func postUDS(path: String, request: [UInt8], timeoutMs: Int, halfClose: Bool = false) -> PostResult {
    let t0 = nowNs()
    var r = postUDSInner(path: path, request: request, deadline: t0 + UInt64(timeoutMs) * 1_000_000, halfClose: halfClose)
    r.innerNs = nowNs() - t0
    return r
}

func postUDSInner(path: String, request: [UInt8], deadline: UInt64, halfClose: Bool) -> PostResult {
    var res = PostResult()
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    if fd < 0 { res.error = "socket"; return res }
    defer { close(fd) }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
    let pb = Array(path.utf8)
    if pb.count >= maxLen { res.error = "path-too-long"; return res }
    withUnsafeMutableBytes(of: &addr.sun_path) { raw in
        for (i, b) in pb.enumerated() { raw[i] = b }; raw[pb.count] = 0
    }
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)

    // non-blocking connect bounded by the deadline
    let fl = fcntl(fd, F_GETFL); _ = fcntl(fd, F_SETFL, fl | O_NONBLOCK)
    let c = withUnsafePointer(to: &addr) { p in
        p.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    if c != 0 {
        if errno == EINPROGRESS || errno == EAGAIN {
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let pr = poll(&pfd, 1, Int32(remainingMs(deadline)))
            if pr <= 0 { res.error = "connect-timeout"; return res }
            var soerr: Int32 = 0; var sl = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &soerr, &sl)
            if soerr != 0 { res.error = soerr == ECONNREFUSED ? "econnrefused" : "connect-err\(soerr)"; return res }
        } else {
            res.error = errno == ENOENT ? "enoent" : (errno == ECONNREFUSED ? "econnrefused" : "connect-errno\(errno)")
            return res
        }
    }
    _ = fcntl(fd, F_SETFL, fl)

    var sent = 0
    while sent < request.count {
        setTimeout(fd, SO_SNDTIMEO, remainingMs(deadline))
        let n = request.withUnsafeBytes { send(fd, $0.baseAddress! + sent, request.count - sent, 0) }
        if n <= 0 { res.error = "send-fail"; return res }
        sent += n
    }
    if halfClose { shutdown(fd, SHUT_WR) }
    if shimNoWait { res.status = 0; return res }

    var buf = [UInt8](); var tmp = [UInt8](repeating: 0, count: 4096)
    var headerEnd = -1; var contentLength = 0
    while true {
        if remainingMs(deadline) <= 0 { res.error = "read-timeout"; return res }
        if useRcvPoll {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&pfd, 1, Int32(remainingMs(deadline))) <= 0 { res.error = "read-timeout"; return res }
        } else {
            setTimeout(fd, SO_RCVTIMEO, remainingMs(deadline))
        }
        let n = recv(fd, &tmp, tmp.count, 0)
        if n < 0 { res.error = (errno == EAGAIN || errno == EWOULDBLOCK) ? "read-timeout" : "recv-err"; return res }
        if n == 0 { if headerEnd < 0 { res.error = "eof-before-headers" }; break }
        buf.append(contentsOf: tmp[0..<n])
        if headerEnd < 0, let i = findCRLFCRLF(buf) {
            headerEnd = i + 4
            if buf.count >= 12 {
                res.status = Int(buf[9] - 48) * 100 + Int(buf[10] - 48) * 10 + Int(buf[11] - 48)
            }
            contentLength = parseContentLength(buf[0..<i])
        }
        if headerEnd >= 0 && buf.count - headerEnd >= contentLength { break }
    }
    if headerEnd >= 0 { res.body = Array(buf[headerEnd...]) }
    return res
}

func findCRLFCRLF(_ b: [UInt8]) -> Int? {
    if b.count < 4 { return nil }
    for i in 0...(b.count - 4) where b[i] == 13 && b[i+1] == 10 && b[i+2] == 13 && b[i+3] == 10 { return i }
    return nil
}
func parseContentLength(_ h: ArraySlice<UInt8>) -> Int {
    let key = Array("content-length:".utf8)
    var i = h.startIndex
    while i + key.count < h.endIndex {
        var ok = true
        for (j, k) in key.enumerated() { var c = h[i + j]; if c >= 65 && c <= 90 { c += 32 }; if c != k { ok = false; break } }
        if ok {
            var j = i + key.count; var v = 0
            while j < h.endIndex, h[j] == 32 { j += 1 }
            while j < h.endIndex, h[j] >= 48, h[j] <= 57 { v = v * 10 + Int(h[j] - 48); j += 1 }
            return v
        }
        i += 1
    }
    return 0
}

public func buildRequest(body: [UInt8]) -> [UInt8] {
    var r = Array("POST /ingest/hook HTTP/1.1\r\nHost: ledge\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: \(body.count)\r\n\r\n".utf8)
    r.append(contentsOf: body); return r
}

/// Hand-assembled JSON envelope (payload embedded verbatim).
public func assembleBody(event: String, payload: [UInt8], claudePid: Int32?, tty: String?) -> [UInt8] {
    var b = Array("{\"v\":1,\"event\":\"\(event)\",\"payload\":".utf8)
    b.append(contentsOf: payload.isEmpty ? Array("{}".utf8) : payload)
    b.append(contentsOf: Array(",\"claudePid\":\(claudePid.map { String($0) } ?? "null"),\"tty\":\(tty.map { "\"\($0)\"" } ?? "null"),\"termProgram\":null,\"ts\":\(nowNs())}".utf8))
    return b
}

public struct ShimArgs {
    public var sock = "", event = "", timeoutMs = 150
    public var ancestry = false, psTty = false, halfClose = false, timing = false, poll = false, noWait = false
    public init(_ a: [String]) {
        if a.count > 1 { sock = a[1] }; if a.count > 2 { event = a[2] }
        if a.count > 3 { timeoutMs = Int(a[3]) ?? 150 }
        for f in a.dropFirst(4) {
            switch f { case "--ancestry": ancestry = true; case "--ps-tty": psTty = true
            case "--poll": poll = true; useRcvPoll = true
            case "--no-wait": noWait = true; shimNoWait = true
            case "--half-close": halfClose = true; case "--timing": timing = true; default: break }
        }
    }
}

public func emitTiming(_ r: PostResult, label: String) {
    let s = "inner_us=\(r.innerNs / 1000) status=\(r.status) err=\(r.error.isEmpty ? "-" : r.error) variant=\(label)\n"
    fputs(s, stderr)
}

/// Decision printing rule: stdout only for PermissionRequest 200 with allow/deny.
public func printDecision(event: String, r: PostResult) {
    guard event == "PermissionRequest", r.status == 200 else { return }
    let s = String(decoding: r.body, as: UTF8.self)
    if s.contains("\"allow\"") {
        print("{\"hookSpecificOutput\":{\"hookEventName\":\"PermissionRequest\",\"decision\":{\"behavior\":\"allow\"}}}")
    }
}

// fwprobe: binds one private LAN address, accepts one connection (or times out), closes.
// Used for P4-12: does macOS show "accept incoming connections?" for an ad-hoc-signed binary
// vs one signed with "Ledge Dev Local"?
//
//   swiftc -O spikes/p4/fwprobe/main.swift -o spikes/p4/out/fwprobe-adhoc
//   usage: fwprobe <private-ipv4> <port> [timeoutSeconds=120]
import Darwin
import Foundation

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data("fwprobe: \(msg)\n".utf8))
    exit(2)
}

func isPrivateV4(_ s: String) -> Bool {
    let p = s.split(separator: ".").compactMap { Int($0) }
    guard p.count == 4, p.allSatisfy({ (0...255).contains($0) }) else { return false }
    if p[0] == 10 { return true }
    if p[0] == 172 && (16...31).contains(p[1]) { return true }
    if p[0] == 192 && p[1] == 168 { return true }
    if p[0] == 169 && p[1] == 254 { return true }
    if p[0] == 100 && (64...127).contains(p[1]) { return true }
    return false
}

let args = CommandLine.arguments
guard args.count >= 3, let port = UInt16(args[2]) else { fail("usage: fwprobe <private-ipv4> <port> [timeoutSeconds]") }
let host = args[1]
guard isPrivateV4(host) else { fail("refusing to bind \(host): not a private IPv4 address (never 0.0.0.0, never public)") }
let timeout = args.count > 3 ? (Int(args[3]) ?? 120) : 120

let fd = socket(AF_INET, SOCK_STREAM, 0)
guard fd >= 0 else { fail("socket: \(String(cString: strerror(errno)))") }
var yes: Int32 = 1
setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

var addr = sockaddr_in()
addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
addr.sin_family = sa_family_t(AF_INET)
addr.sin_port = port.bigEndian
guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { fail("inet_pton failed for \(host)") }

let bound = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
}
guard bound == 0 else { fail("bind \(host):\(port): \(String(cString: strerror(errno)))") }
guard listen(fd, 1) == 0 else { fail("listen: \(String(cString: strerror(errno)))") }
print("fwprobe listening on \(host):\(port) for \(timeout)s (pid \(getpid())). Answer the macOS prompt if one appears, then run on the iPad: http://\(host):\(port)/")
fflush(stdout)

var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
let rc = poll(&pfd, 1, Int32(timeout * 1000))
if rc > 0 {
    var peer = sockaddr_in()
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    let c = withUnsafeMutablePointer(to: &peer) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(fd, $0, &len) }
    }
    if c >= 0 {
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var a = peer.sin_addr
        inet_ntop(AF_INET, &a, &buf, socklen_t(INET_ADDRSTRLEN))
        print("accepted a connection from \(String(cString: buf)); closing")
        close(c)
    }
} else {
    print("timeout: no connection arrived (this still tells you whether a prompt appeared at bind/listen)")
}
close(fd)

// Raw-POSIX shim: Darwin only, hand-assembled JSON. Always exits 0 (fail open).
import Darwin
import ShimCore

signal(SIGPIPE, SIG_IGN)
let a = ShimArgs(CommandLine.arguments)
let payload = readAllStdin()
var pid: Int32? = nil
var tty: String? = nil
if a.ancestry { pid = ancestry().pid }
if a.psTty { tty = psTty(pid: pid ?? getppid()) }
let body = assembleBody(event: a.event, payload: payload, claudePid: pid, tty: tty)
let r = postUDS(path: a.sock, request: buildRequest(body: body), timeoutMs: a.timeoutMs, halfClose: a.halfClose)
if a.timing { emitTiming(r, label: "posix") }
printDecision(event: a.event, r: r)
exit(0)

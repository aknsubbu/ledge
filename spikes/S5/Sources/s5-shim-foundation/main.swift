// Same shim but the JSON envelope is built with Foundation JSONSerialization (parse stdin, re-serialize).
import Foundation
import ShimCore

signal(SIGPIPE, SIG_IGN)
let a = ShimArgs(CommandLine.arguments)
let payload = readAllStdin()
var pid: Int32? = nil
var tty: String? = nil
if a.ancestry { pid = ancestry().pid }
if a.psTty { tty = psTty(pid: pid ?? getppid()) }
let obj: Any = (try? JSONSerialization.jsonObject(with: Data(payload))) ?? [String: Any]()
let env: [String: Any] = ["v": 1, "event": a.event, "payload": obj,
                          "claudePid": pid.map { Int($0) } as Any? ?? NSNull(),
                          "tty": tty ?? NSNull(), "termProgram": NSNull(), "ts": Int(nowNs())]
let body = [UInt8]((try? JSONSerialization.data(withJSONObject: env)) ?? Data("{}".utf8))
let r = postUDS(path: a.sock, request: buildRequest(body: body), timeoutMs: a.timeoutMs, halfClose: a.halfClose)
if a.timing { emitTiming(r, label: "foundation") }
printDecision(event: a.event, r: r)
exit(0)

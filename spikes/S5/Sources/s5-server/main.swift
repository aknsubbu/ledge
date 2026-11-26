// S5 spike server: two Hummingbird Applications (UDS ingest + 127.0.0.1 TCP) in one ServiceGroup.
// Env: S5_UDS (socket path), S5_TCP_PORT, S5_LOG (log file), S5_HOLD_MODE, S5_HOLD_MAX_MS
//   S5_HOLD_MODE = plain          collect body, hold, poll Task.isCancelled (no inbound-close wrapper)
//                | consume-wrap   body.consumeWithCancellationOnInboundClose { collect; hold }
//                | collect-then-wrap  collect body first, then body.withCancellationOnInboundClose { hold }
import Foundation
import Hummingbird
import Logging
import NIOCore
import ServiceLifecycle

let env = ProcessInfo.processInfo.environment
let udsPath = env["S5_UDS"] ?? "/tmp/s5.sock"
let tcpPort = Int(env["S5_TCP_PORT"] ?? "47899") ?? 47899
let logPath = env["S5_LOG"] ?? "/dev/null"
let holdMode = env["S5_HOLD_MODE"] ?? "consume-wrap"
let holdMaxMs = Int(env["S5_HOLD_MAX_MS"] ?? "30000") ?? 30000

final class Shared: @unchecked Sendable {
    let lock = NSLock()
    let t0 = DispatchTime.now().uptimeNanoseconds
    var active = 0, cancelled = 0, completed = 0, started = 0
    var releaseGen = 0
    func ms() -> Double { Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 }
    func log(_ s: String) {
        lock.lock(); defer { lock.unlock() }
        let line = String(format: "%10.3f ", ms()) + s + "\n"
        if let h = FileHandle(forWritingAtPath: logPath) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            FileManager.default.createFile(atPath: logPath, contents: line.data(using: .utf8))
        }
    }
    func bump(_ f: (Shared) -> Void) { lock.lock(); f(self); lock.unlock() }
}
let S = Shared()

struct HookEnvelope: Decodable { let v: Int?; let event: String? }

enum HoldResult { case released, timedOut, cancelled }

/// The "approval wait": poll every 20 ms so we can stamp the exact time cancellation is observed.
func hold(id: Int) async -> HoldResult {
    let start = S.ms()
    let gen0 = S.lock.withLock { S.releaseGen }
    while S.ms() - start < Double(holdMaxMs) {
        if Task.isCancelled { return .cancelled }
        if S.lock.withLock({ S.releaseGen }) != gen0 { return .released }
        do { try await Task.sleep(for: .milliseconds(20)) } catch { return .cancelled }
    }
    return .timedOut
}

func runHold(id: Int, event: String) async -> Response {
    S.bump { $0.active += 1 }
    S.log("hold-start id=\(id) event=\(event) mode=\(holdMode)")
    let r = await hold(id: id)
    S.bump { $0.active -= 1 }
    switch r {
    case .cancelled:
        S.bump { $0.cancelled += 1 }
        S.log("hold-CANCELLED id=\(id)")
        return Response(status: .noContent)
    case .released, .timedOut:
        S.bump { $0.completed += 1 }
        S.log("hold-end id=\(id) result=\(r == .released ? "released" : "timeout") (task was NOT cancelled)")
        return Response(status: .ok, headers: [.contentType: "application/json"],
                        body: .init(byteBuffer: ByteBuffer(string: "{\"decision\":\"allow\"}")))
    }
}

func parseEvent(_ buf: ByteBuffer) -> String {
    let data = Data(buf.readableBytesView)
    return (try? JSONDecoder().decode(HookEnvelope.self, from: data))?.event ?? "?"
}

let ingest = Router<BasicRequestContext>()
ingest.post("/ingest/hook") { request, context -> Response in
    let id = S.lock.withLock { S.started += 1; return S.started }
    switch holdMode {
    case "plain":
        let body = try await request.body.collect(upTo: 1 << 20)
        let ev = parseEvent(body)
        if ev != "PermissionRequest" { S.log("fast id=\(id) event=\(ev)"); return Response(status: .noContent) }
        return await runHold(id: id, event: ev)
    case "collect-then-wrap":
        let body = try await request.body.collect(upTo: 1 << 20)
        let ev = parseEvent(body)
        if ev != "PermissionRequest" { S.log("fast id=\(id) event=\(ev)"); return Response(status: .noContent) }
        return try await request.body.withCancellationOnInboundClose {
            await runHold(id: id, event: ev)
        }
    default: // consume-wrap
        return try await request.body.consumeWithCancellationOnInboundClose { body in
            let buf = try await body.collect(upTo: 1 << 20)
            let ev = parseEvent(buf)
            if ev != "PermissionRequest" { S.log("fast id=\(id) event=\(ev)"); return Response(status: .noContent) }
            return await runHold(id: id, event: ev)
        }
    }
}

let tcp = Router<BasicRequestContext>()
tcp.get("/ping") { _, _ in "pong-tcp" }
tcp.get("/state") { _, _ -> String in
    S.lock.withLock { "{\"active\":\(S.active),\"cancelled\":\(S.cancelled),\"completed\":\(S.completed),\"started\":\(S.started)}" }
}
tcp.post("/release") { _, _ -> String in
    S.lock.withLock { S.releaseGen += 1 }
    return "released"
}

var logger = Logger(label: "s5")
logger.logLevel = .warning

let udsApp = Application(router: ingest,
    configuration: .init(address: .unixDomainSocket(path: udsPath), serverName: "s5-uds"),
    logger: logger)
let tcpApp = Application(router: tcp,
    configuration: .init(address: .hostname("127.0.0.1", port: tcpPort), serverName: "s5-tcp"),
    logger: logger)
let group = ServiceGroup(services: [udsApp, tcpApp],
                         gracefulShutdownSignals: [.sigterm, .sigint], logger: logger)
S.log("server-start mode=\(holdMode) uds=\(udsPath) pathlen=\(udsPath.utf8.count) tcp=\(tcpPort) pid=\(getpid())")
do { try await group.run() } catch { S.log("server-error \(error)") }
S.log("server-exit")

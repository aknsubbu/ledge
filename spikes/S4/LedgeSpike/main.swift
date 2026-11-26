// LedgeSpike: S4 spike app. Requests/prints TCC status as JSON. NEVER run its binary directly from a
// shell (TCC would attribute prompts to the terminal); always launch via `open` (see run-app.sh).
import AppKit
import AVFoundation
import ApplicationServices
import CoreGraphics
import EventKit

func arg(_ name: String) -> String? {
    let a = CommandLine.arguments
    guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
    return a[i + 1]
}
func flag(_ name: String) -> Bool { CommandLine.arguments.contains(name) }

let mode = arg("--mode") ?? "status"            // status | request
let outPath = arg("--out")
let only: Set<String>? = arg("--only").map { Set($0.split(separator: ",").map(String.init)) }
let timeoutSecs = Double(arg("--timeout") ?? "0") ?? 0   // 0 = wait forever (human prompts)
let spawnChild = flag("--child")
func want(_ s: String) -> Bool { only == nil || only!.contains(s) }

func ekName(_ s: EKAuthorizationStatus) -> String {
    switch s {
    case .notDetermined: return "notDetermined"
    case .restricted: return "restricted"
    case .denied: return "denied"
    case .fullAccess: return "fullAccess"
    case .writeOnly: return "writeOnly"
    case .authorized: return "authorized(legacy)"
    @unknown default: return "unknown(\(s.rawValue))"
    }
}
func avName(_ s: AVAuthorizationStatus) -> String {
    switch s {
    case .notDetermined: return "notDetermined"
    case .restricted: return "restricted"
    case .denied: return "denied"
    case .authorized: return "authorized"
    @unknown default: return "unknown(\(s.rawValue))"
    }
}
func automationName(_ code: Int32) -> String {
    switch code {
    case 0: return "granted"
    case -1744: return "notDetermined(wouldRequireConsent)"
    case -1743: return "denied(notPermitted)"
    case -600: return "targetNotRunning"
    default: return "OSStatus(\(code))"
    }
}
func automationStatus(_ bundleID: String, ask: Bool) -> String {
    let d = NSAppleEventDescriptor(bundleIdentifier: bundleID)
    guard let p = d.aeDesc else { return "noDescriptor" }
    return automationName(AEDeterminePermissionToAutomateTarget(p, typeWildCard, typeWildCard, ask))
}

/// Non-prompting snapshot of every service.
func snapshot() -> [String: String] {
    [
        "calendar": ekName(EKEventStore.authorizationStatus(for: .event)),
        "reminders": ekName(EKEventStore.authorizationStatus(for: .reminder)),
        "accessibility": AXIsProcessTrusted() ? "trusted" : "notTrusted",
        "screenRecording": CGPreflightScreenCaptureAccess() ? "granted" : "notGranted",
        "automationTerminal": automationStatus("com.apple.Terminal", ask: false),
        "microphone": avName(AVCaptureDevice.authorizationStatus(for: .audio)),
    ]
}

func ms(since t: Date) -> Int { Int(Date().timeIntervalSince(t) * 1000) }

/// Races `op` against the timeout (0 = none).
func raced(_ op: @escaping @Sendable () async -> String) async -> String {
    if timeoutSecs <= 0 { return await op() }
    return await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
        let lock = NSLock(); nonisolated(unsafe) var done = false
        let finish: @Sendable (String) -> Void = { r in
            lock.lock(); defer { lock.unlock() }
            if !done { done = true; c.resume(returning: r) }
        }
        Task { finish(await op()) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSecs) { finish("TIMEOUT(\(Int(timeoutSecs))s: prompt pending or call hung)") }
    }
}

func runRequests() async -> [String: [String: Any]] {
    var r: [String: [String: Any]] = [:]
    func rec(_ k: String, _ t: Date, _ result: String) { r[k] = ["result": result, "elapsedMs": ms(since: t)] }

    if want("calendar") {
        let t = Date()
        let res = await raced {
            do { let ok = try await EKEventStore().requestFullAccessToEvents(); return "granted=\(ok)" }
            catch { return "error: \((error as NSError).domain)#\((error as NSError).code) \(error.localizedDescription)" }
        }
        rec("calendar", t, res)
    }
    if want("reminders") {
        let t = Date()
        let res = await raced {
            do { let ok = try await EKEventStore().requestFullAccessToReminders(); return "granted=\(ok)" }
            catch { return "error: \((error as NSError).domain)#\((error as NSError).code) \(error.localizedDescription)" }
        }
        rec("reminders", t, res)
    }
    if want("microphone") {
        let t = Date()
        let res = await raced { "granted=\(await AVCaptureDevice.requestAccess(for: .audio))" }
        rec("microphone", t, res)
    }
    if want("automationTerminal") {
        let t = Date()
        let res = await raced {
            await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
                DispatchQueue.main.async {
                    var err: NSDictionary?
                    let s = NSAppleScript(source: "tell application \"Terminal\" to count windows")
                    let d = s?.executeAndReturnError(&err)
                    if let err { c.resume(returning: "error: \(err["NSAppleScriptErrorNumber"] ?? "?") \(err["NSAppleScriptErrorMessage"] ?? "")") }
                    else { c.resume(returning: "ok windows=\(d?.int32Value ?? -1)") }
                }
            }
        }
        rec("automationTerminal", t, res)
    }
    if want("accessibility") {
        let t = Date()
        let trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        rec("accessibility", t, "promptCallReturned trusted=\(trusted) (non-blocking; user must toggle in System Settings)")
    }
    if want("screenRecording") {
        let t = Date()
        let g = CGRequestScreenCaptureAccess()
        rec("screenRecording", t, "promptCallReturned granted=\(g) (non-blocking; user must toggle in System Settings)")
    }
    return r
}

func runChild() -> Any {
    let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/probe-child")
    let p = Process(); p.executableURL = url
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
    do { try p.run() } catch { return ["error": "\(error)"] }
    p.waitUntilExit()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    if let j = try? JSONSerialization.jsonObject(with: data) { return j }
    return ["raw": String(data: data, encoding: .utf8) ?? "", "exit": p.terminationStatus]
}

func emit(_ obj: [String: Any]) {
    let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    if let outPath { try? data.write(to: URL(fileURLWithPath: outPath)) }
    else { FileHandle.standardOutput.write(data) }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        Task {
            let started = Date()
            var doc: [String: Any] = [
                "bundleID": Bundle.main.bundleIdentifier ?? "?",
                "buildTag": buildTag,
                "mode": mode,
                "pid": getpid(),
                "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
                "startedAt": ISO8601DateFormatter().string(from: started),
                "statusBefore": snapshot(),
            ]
            if mode == "request" { doc["requests"] = await runRequests() }
            doc["statusAfter"] = snapshot()
            if spawnChild { doc["childSpawnedByApp"] = runChild() }
            doc["finishedAt"] = ISO8601DateFormatter().string(from: Date())
            emit(doc)
            exit(0)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()

// probe-child: status-only (never prompts). Reports what THIS process sees for each TCC service.
import AVFoundation
import ApplicationServices
import CoreGraphics
import EventKit
import Foundation

func ek(_ s: EKAuthorizationStatus) -> String {
    switch s {
    case .notDetermined: return "notDetermined"
    case .restricted: return "restricted"
    case .denied: return "denied"
    case .fullAccess: return "fullAccess"
    case .writeOnly: return "writeOnly"
    case .authorized: return "authorized(legacy)"
    @unknown default: return "unknown"
    }
}
func av(_ s: AVAuthorizationStatus) -> String {
    switch s {
    case .notDetermined: return "notDetermined"
    case .restricted: return "restricted"
    case .denied: return "denied"
    case .authorized: return "authorized"
    @unknown default: return "unknown"
    }
}
func auto(_ bid: String) -> String {
    let d = NSAppleEventDescriptor(bundleIdentifier: bid)
    guard let p = d.aeDesc else { return "noDescriptor" }
    let c = AEDeterminePermissionToAutomateTarget(p, typeWildCard, typeWildCard, false)
    switch c {
    case 0: return "granted"
    case -1744: return "notDetermined(wouldRequireConsent)"
    case -1743: return "denied(notPermitted)"
    case -600: return "targetNotRunning"
    default: return "OSStatus(\(c))"
    }
}
// Real Apple-Events attempt (the spec'd NSAppleScript). Only with --apple-script; it can prompt if
// attributed to an app, so the shell-launched control run never passes it.
var scriptResult: String? = nil
if CommandLine.arguments.contains("--apple-script") {
    var err: NSDictionary?
    let d = NSAppleScript(source: "tell application \"Terminal\" to count windows")?.executeAndReturnError(&err)
    scriptResult = err != nil ? "error \(err!["NSAppleScriptErrorNumber"] ?? "?")" : "ok windows=\(d?.int32Value ?? -1)"
}
var o: [String: Any] = [
    "who": "probe-child",
    "pid": getpid(), "ppid": getppid(),
    "calendar": ek(EKEventStore.authorizationStatus(for: .event)),
    "reminders": ek(EKEventStore.authorizationStatus(for: .reminder)),
    "accessibility": AXIsProcessTrusted() ? "trusted" : "notTrusted",
    "screenRecording": CGPreflightScreenCaptureAccess() ? "granted" : "notGranted",
    "automationTerminal": auto("com.apple.Terminal"),
    "microphone": av(AVCaptureDevice.authorizationStatus(for: .audio)),
]
if let scriptResult { o["appleScriptTerminal"] = scriptResult }
let data = try! JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])
FileHandle.standardOutput.write(data)

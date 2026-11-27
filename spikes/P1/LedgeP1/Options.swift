import Foundation

struct Options {
    var out = ""                 // JSONL path (run.sh always passes it; fallback is the temp dir)
    var label = ""
    var screen: String?          // index | main | sidecar | 2518x1836 | name substring
    var fullscreen = false       // enter native fullscreen on --screen
    var listOnly = false         // log screens then quit
    var autoQuit: Double?        // seconds
    var reattach = false         // when a matching display reappears, move/fullscreen there again
    var selftest = false         // dispatch synthetic JS events (isTrusted=false) to prove the pipeline
    var page = ""                // override probe.html path

    static func parse(_ a: [String]) -> Options {
        var o = Options()
        var i = 1
        func next() -> String? { i += 1; return i < a.count ? a[i] : nil }
        while i < a.count {
            switch a[i] {
            case "--out": o.out = next() ?? ""
            case "--label": o.label = next() ?? ""
            case "--screen": o.screen = next()
            case "--fullscreen": o.fullscreen = true
            case "--list": o.listOnly = true
            case "--auto-quit": o.autoQuit = Double(next() ?? "")
            case "--reattach": o.reattach = true
            case "--selftest": o.selftest = true
            case "--page": o.page = next() ?? ""
            default: break   // ignore system-injected args
            }
            i += 1
        }
        if o.out.isEmpty {
            let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
            o.out = FileManager.default.temporaryDirectory.appendingPathComponent("p1-\(f.string(from: Date())).jsonl").path
        }
        return o
    }
}

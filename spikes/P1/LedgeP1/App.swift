import AppKit
import WebKit
import CoreGraphics
import Darwin
import notify

private let log = JSONLog.shared

final class P1App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    let opts: Options
    var window: NSWindow!
    var web: WKWebView!
    var known: [UInt32: [String: Any]] = [:]       // displayID -> last known info (survives the NSScreen going away)
    var targetSpec: String?
    var targetFullscreen = false
    var lastDragLog = Date.distantPast
    var lastMoveLog = Date.distantPast
    var changeSeq = 0
    var notifyTokens: [Int32] = []

    init(options: Options) {
        opts = options
        super.init()
    }

    // MARK: lifecycle

    func applicationDidFinishLaunching(_ n: Notification) {
        log.open(opts.out)
        NSSetUncaughtExceptionHandler { e in
            JSONLog.shared.write("uncaught-exception", ["name": e.name.rawValue, "reason": e.reason ?? "",
                                                        "stack": e.callStackSymbols.prefix(12).map { $0 }])
        }
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { JSONLog.shared.write("signal", ["sig": Int(sig)]); NSApp.terminate(nil) }
            src.resume()
            signalSources.append(src)
        }
        log.write("launch", [
            "label": opts.label, "args": Array(CommandLine.arguments.dropFirst()), "log": opts.out,
            "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
            "screensHaveSeparateSpaces": NSScreen.screensHaveSeparateSpaces,
            "pid": getpid(),
        ])
        buildMenu()
        buildWindow()
        snapshotScreens(reason: "launch")
        observe()

        if opts.listOnly {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { NSApp.terminate(nil) }
            return
        }
        if let spec = opts.screen {
            targetSpec = spec
            targetFullscreen = opts.fullscreen
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
                if let s = Screens.resolve(spec) {
                    place(on: s, fullscreen: opts.fullscreen, reason: "cli")
                } else {
                    log.write("screen-target-miss", ["spec": spec, "screens": Screens.all()])
                }
            }
        }
        if let t = opts.autoQuit {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { NSApp.terminate(nil) }
        }
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [self] _ in
            log.write("heartbeat", ["window": windowState()])
        }
    }

    var signalSources: [DispatchSourceSignal] = []

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ n: Notification) {
        log.write("quit", ["window": windowState()])
    }

    // MARK: window

    func buildWindow() {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(self, name: "p1")
        web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = self
        let primary = Screens.resolve("primary") ?? NSScreen.screens[0]
        let vf = primary.visibleFrame
        let size = CGSize(width: min(1000, vf.width - 80), height: min(700, vf.height - 80))
        window = NSWindow(contentRect: CGRect(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2,
                                              width: size.width, height: size.height),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Ledge P1 probe"
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = web
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        var pageURL = URL(fileURLWithPath: opts.page)
        if opts.page.isEmpty {
            pageURL = Bundle.main.url(forResource: "probe", withExtension: "html")
                ?? URL(fileURLWithPath: "probe.html")
        }
        web.loadFileURL(pageURL, allowingReadAccessTo: pageURL.deletingLastPathComponent())
        log.write("window-created", ["page": pageURL.path, "window": windowState()])
    }

    func windowState() -> [String: Any] {
        guard let w = window else { return ["window": "none"] }
        var d: [String: Any] = [
            "frame": w.frame,
            "isFullScreen": w.styleMask.contains(.fullScreen),
            "isVisible": w.isVisible,
            "isMiniaturized": w.isMiniaturized,
            "isOnActiveSpace": w.isOnActiveSpace,
            "occluded": !w.occlusionState.contains(.visible),
            "isKey": w.isKeyWindow,
            "appActive": NSApp.isActive,
            "windowCount": NSApp.windows.count,
            "screenCount": NSScreen.screens.count,
        ]
        d["screen"] = w.screen.map { Screens.brief($0) } ?? NSNull()
        return d
    }

    // MARK: screens

    func snapshotScreens(reason: String) {
        let list = Screens.all()
        known = [:]
        for s in list { if let id = s["displayID"] as? UInt32 { known[id] = s } }
        log.write("screens", ["reason": reason, "count": list.count, "screens": list,
                              "sidecarCandidates": list.filter { ($0["is2518x1836"] as? Bool) == true }.map { $0["name"] ?? "" }])
        pushScreensToPage()
    }

    func pushScreensToPage() {
        guard let data = try? JSONSerialization.data(withJSONObject: clean(Screens.all()), options: []),
              let js = String(data: data, encoding: .utf8) else { return }
        web?.evaluateJavaScript("window.p1Screens && window.p1Screens(\(js))", completionHandler: nil)
    }

    func screenParametersChanged() {
        changeSeq += 1
        let seq = changeSeq
        let before = known
        let list = Screens.all()
        let nowIDs = Set(list.compactMap { $0["displayID"] as? UInt32 })
        let removed = before.keys.filter { !nowIDs.contains($0) }
        let added = list.filter { !before.keys.contains(($0["displayID"] as? UInt32) ?? 0) }
        log.write("screen-params-changed", [
            "seq": seq, "count": list.count, "screens": list,
            "removedIDs": removed, "addedIDs": added.compactMap { $0["displayID"] },
            "window": windowState(),
        ])
        for id in removed {
            log.write("screen-removed", ["seq": seq, "displayID": id, "lastKnown": before[id] ?? [:],
                                         "windowAtRemoval": windowState()])
        }
        for a in added { log.write("screen-added", ["seq": seq, "screen": a, "window": windowState()]) }
        known = [:]
        for s in list { if let id = s["displayID"] as? UInt32 { known[id] = s } }
        pushScreensToPage()

        // Settling snapshots: what did macOS do to the window (moved? left fullscreen? hidden?)
        for delay in [0.25, 1.0, 3.0, 8.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
                log.write("window-state", ["seq": seq, "afterSeconds": delay, "window": windowState()])
                if delay == 1.0 { web?.evaluateJavaScript("window.p1Env && window.p1Env('after-screen-change-\(seq)')", completionHandler: nil) }
            }
        }
        if opts.reattach, !added.isEmpty, let spec = targetSpec {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [self] in
                if let s = Screens.resolve(spec),
                   added.contains(where: { ($0["displayID"] as? UInt32) == Screens.displayID(s) }) {
                    log.write("reattach", ["spec": spec, "to": Screens.brief(s)])
                    place(on: s, fullscreen: targetFullscreen, reason: "reattach")
                }
            }
        }
    }

    // MARK: placement / fullscreen

    func place(on s: NSScreen, fullscreen: Bool, reason: String) {
        guard let w = window else { return }
        let id = Screens.displayID(s)
        log.write("place-request", ["reason": reason, "to": Screens.brief(s), "fullscreen": fullscreen,
                                    "before": windowState()])
        let wasFS = w.styleMask.contains(.fullScreen)
        let move = { [self] in
            let vf = s.visibleFrame
            let size = CGSize(width: min(1000, vf.width - 80), height: min(700, vf.height - 80))
            w.setFrame(CGRect(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2,
                              width: size.width, height: size.height), display: true)
            w.makeKeyAndOrderFront(nil)
            log.write("placed", ["reason": reason, "displayID": id, "window": windowState()])
            if fullscreen {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [self] in
                    if !w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
                    for d in [1.0, 3.0] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + d) {
                            log.write("fullscreen-result", ["afterSeconds": d, "reason": reason, "window": self.windowState()])
                        }
                    }
                }
            }
        }
        if wasFS {
            w.toggleFullScreen(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: move)
        } else {
            move()
        }
    }

    func runCommand(_ cmd: String) {
        log.write("command", ["cmd": cmd, "window": windowState()])
        switch cmd {
        case "list": snapshotScreens(reason: "command")
        case "state": log.write("window-state", ["tag": "command", "window": windowState()])
        case "fullscreen": window.toggleFullScreen(nil)
        case "windowed": if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        case "main": if let s = Screens.resolve("primary") { place(on: s, fullscreen: false, reason: "command-main") }
        case "sidecar":
            targetSpec = "sidecar"; targetFullscreen = true
            if let s = Screens.resolve("sidecar") { place(on: s, fullscreen: true, reason: "command-sidecar") }
            else { log.write("screen-target-miss", ["spec": "sidecar", "screens": Screens.all()]) }
        case "next":
            let screens = NSScreen.screens
            guard !screens.isEmpty else { return }
            let cur = window.screen.flatMap { screens.firstIndex(of: $0) } ?? 0
            let s = screens[(cur + 1) % screens.count]
            targetSpec = String((cur + 1) % screens.count); targetFullscreen = false
            place(on: s, fullscreen: false, reason: "command-next")
        case "quit": NSApp.terminate(nil)
        default: log.write("command-unknown", ["cmd": cmd])
        }
    }

    // MARK: observation

    func observe() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [self] _ in
            log.write("NSApplicationDidChangeScreenParameters", ["screenCount": NSScreen.screens.count])
            screenParametersChanged()
        }
        let wnames: [NSNotification.Name] = [
            NSWindow.willEnterFullScreenNotification, NSWindow.didEnterFullScreenNotification,
            NSWindow.willExitFullScreenNotification, NSWindow.didExitFullScreenNotification,
            NSWindow.didChangeScreenNotification, NSWindow.didChangeScreenProfileNotification,
            NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification,
            NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
            NSWindow.willCloseNotification, NSWindow.didMoveNotification, NSWindow.didResizeNotification,
        ]
        for n in wnames {
            nc.addObserver(forName: n, object: nil, queue: .main) { [self] note in
                guard (note.object as? NSWindow) === window else { return }
                if n == NSWindow.didMoveNotification || n == NSWindow.didResizeNotification {
                    guard Date().timeIntervalSince(lastMoveLog) > 0.3 else { return }
                    lastMoveLog = Date()
                }
                log.write("window-event", ["event": n.rawValue.replacingOccurrences(of: "NSWindow", with: ""),
                                           "window": windowState()])
            }
        }
        let wn = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                  NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.willSleepNotification,
                  NSWorkspace.didWakeNotification] {
            wn.addObserver(forName: n, object: nil, queue: .main) { _ in log.write("workspace-event", ["event": n.rawValue]) }
        }
        // Low-level display reconfiguration (add/remove/mirror/mode) straight from CoreGraphics.
        CGDisplayRegisterReconfigurationCallback({ id, flags, _ in
            var names: [String] = []
            let table: [(CGDisplayChangeSummaryFlags, String)] = [
                (.beginConfigurationFlag, "begin"), (.movedFlag, "moved"), (.setMainFlag, "setMain"),
                (.setModeFlag, "setMode"), (.addFlag, "add"), (.removeFlag, "remove"),
                (.enabledFlag, "enabled"), (.disabledFlag, "disabled"), (.mirrorFlag, "mirror"),
                (.unMirrorFlag, "unmirror"), (.desktopShapeChangedFlag, "desktopShapeChanged"),
            ]
            for (f, n) in table where flags.contains(f) { names.append(n) }
            JSONLog.shared.write("cg-display-reconfig", ["displayID": id, "flags": names, "raw": flags.rawValue])
        }, nil)

        // Native pointer view: does AppKit see Pencil pressure / tablet events before WebKit does?
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown,
                                           .tabletPoint, .tabletProximity, .pressure]
        NSEvent.addLocalMonitorForEvents(matching: mask) { [self] e in
            logNative(e)
            return e
        }
        // Darwin notifications so the human can drive the app from Terminal: notifyutil -p dev.ledge.p1.<cmd>
        for cmd in ["list", "state", "fullscreen", "windowed", "main", "sidecar", "next", "quit"] {
            var tok: Int32 = 0
            notify_register_dispatch("dev.ledge.p1.\(cmd)", &tok, .main) { [self] _ in runCommand(cmd) }
            notifyTokens.append(tok)
        }
    }

    func logNative(_ e: NSEvent) {
        var d: [String: Any] = ["type": e.type.rawValue, "typeName": nativeTypeName(e.type),
                                "windowScreen": e.window?.screen?.localizedName ?? NSNull()]
        switch e.type {
        case .leftMouseDragged:
            guard Date().timeIntervalSince(lastDragLog) > 0.1 else { return }
            lastDragLog = Date()
            fallthrough
        case .leftMouseDown, .leftMouseUp, .rightMouseDown:
            d["pressure"] = e.pressure
            d["subtype"] = e.subtype.rawValue          // 0 mouse, 1 tabletPoint, 2 tabletProximity, 3 touch
            d["clickCount"] = e.clickCount
            if e.subtype == .tabletPoint { d["tilt"] = e.tilt; d["tabletPressure"] = e.pressure; d["isTabletPoint"] = true }
        case .tabletPoint:
            d["pressure"] = e.pressure; d["tilt"] = e.tilt; d["rotation"] = e.rotation
        case .tabletProximity:
            d["entering"] = e.isEnteringProximity; d["pointingDevice"] = e.pointingDeviceType.rawValue
        case .pressure:
            d["pressure"] = e.pressure; d["stage"] = e.stage
        default: break
        }
        log.write("native-event", d)
    }

    func nativeTypeName(_ t: NSEvent.EventType) -> String {
        switch t {
        case .leftMouseDown: return "leftMouseDown"
        case .leftMouseUp: return "leftMouseUp"
        case .leftMouseDragged: return "leftMouseDragged"
        case .rightMouseDown: return "rightMouseDown"
        case .tabletPoint: return "tabletPoint"
        case .tabletProximity: return "tabletProximity"
        case .pressure: return "pressure"
        default: return "other"
        }
    }

    // MARK: JS bridge

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let body = m.body as? [String: Any] else { log.write("js-raw", ["body": "\(m.body)"]); return }
        let type = (body["type"] as? String) ?? "unknown"
        if type == "cmd", let cmd = body["cmd"] as? String { runCommand(cmd); return }
        var payload = body
        payload.removeValue(forKey: "type")
        log.write("js-\(type)", payload)
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        log.write("page-loaded", ["url": w.url?.path ?? ""])
        pushScreensToPage()
        if opts.selftest {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
                web.evaluateJavaScript("window.p1SelfTest && window.p1SelfTest()", completionHandler: nil)
            }
        }
    }

    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) {
        log.write("page-error", ["error": e.localizedDescription])
    }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        log.write("page-error", ["error": e.localizedDescription])
    }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        log.write("webcontent-process-terminated")
    }

    // MARK: menu

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Quit LedgeP1", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let pItem = NSMenuItem(); main.addItem(pItem)
        let pm = NSMenu(title: "Probe"); pItem.submenu = pm
        func add(_ t: String, _ cmd: String, _ key: String) {
            let it = NSMenuItem(title: t, action: #selector(menuCommand(_:)), keyEquivalent: key)
            it.keyEquivalentModifierMask = [.command, .option]
            it.representedObject = cmd; it.target = self
            pm.addItem(it)
        }
        add("List screens", "list", "l")
        add("Log window state", "state", "s")
        add("Move to next screen (windowed)", "next", "n")
        add("Move to primary (windowed)", "main", "m")
        add("Move to Sidecar 2518x1836 + fullscreen", "sidecar", "d")
        add("Toggle fullscreen", "fullscreen", "f")
        add("Exit fullscreen", "windowed", "w")
        NSApp.mainMenu = main
    }

    @objc func menuCommand(_ s: NSMenuItem) { if let c = s.representedObject as? String { runCommand(c) } }
}

import AppKit
import LedgeCore
import WebKit

@MainActor
final class WebWindow: NSObject, NSWindowDelegate, WKNavigationDelegate {
    private let window: NSWindow
    private let webView: WKWebView
    private let framesURL: URL
    private let origin: URL
    private var frames: [String: CGRect]
    private var target: String?
    private var placementName: String?
    private var pendingPlacement = false
    private var transitionInProgress = false
    private var fullscreenDisplay: String?
    private var navigation: Task<Void, Never>?

    var isKey: Bool { window.isKeyWindow }
    var isVisible: Bool { window.isVisible && !window.isMiniaturized }

    init(url: URL, framesURL: URL) {
        self.framesURL = framesURL
        origin = url
        frames = (try? Data(contentsOf: framesURL)).flatMap { try? JSONDecoder().decode([String: CGRect].self, from: $0) } ?? [:]
        webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1152, height: 792),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = "Ledge"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.collectionBehavior = .fullScreenPrimary
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.center()
        window.delegate = self
        webView.navigationDelegate = self
        webView.load(URLRequest(url: url))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else {
            decisionHandler(.cancel)
            return
        }
        if url.scheme == origin.scheme, url.host == origin.host, url.port == origin.port,
           url.user == nil, url.password == nil {
            if action.targetFrame == nil {
                decisionHandler(.cancel)
                webView.load(action.request)
            } else {
                decisionHandler(.allow)
            }
            return
        }
        decisionHandler(.cancel)
        if action.navigationType == .linkActivated,
           action.sourceFrame.isMainFrame, url.scheme == "https" || url.scheme == "http" {
            NSWorkspace.shared.open(url)
        }
    }

    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hide() { window.orderOut(nil) }

    func setTarget(_ name: String?) {
        guard placementName == nil || target != name else { return }
        target = name
        place(force: true)
    }

    func screensChanged() { place(force: false) }

    private func place(force: Bool) {
        let screens = NSScreen.screens.map { screen in
            ScreenInfo(id: (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue ?? 0,
                       name: screen.localizedName, frame: screen.frame, visibleFrame: screen.visibleFrame,
                       isMain: screen == NSScreen.screens.first)
        }
        guard let chosen = WindowPlacer.target(target, screens: screens) else { return }
        let choiceChanged = placementName != chosen.name
        if transitionInProgress {
            pendingPlacement = pendingPlacement || force || choiceChanged
            return
        }
        if window.styleMask.contains(.fullScreen) {
            let fullscreenDisplayVanished = fullscreenDisplay.map { name in !screens.contains { $0.name == name } } ?? false
            if choiceChanged || fullscreenDisplayVanished {
                pendingPlacement = true
                window.toggleFullScreen(nil)
            }
            return
        }
        var frame = window.frame
        if force || choiceChanged {
            frame = frames[chosen.name] ??
                CGRect(x: chosen.visibleFrame.midX - frame.width / 2, y: chosen.visibleFrame.midY - frame.height / 2,
                       width: frame.width, height: frame.height)
        }
        placementName = chosen.name
        let fitted = clampFrame(frame, to: force || choiceChanged ? [chosen.visibleFrame] : screens.map(\.visibleFrame))
        if fitted != window.frame { window.setFrame(fitted, display: true) }
    }

    func toggleFullScreen() {
        guard !transitionInProgress else { return }
        if !window.styleMask.contains(.fullScreen) { place(force: true) }
        window.toggleFullScreen(nil)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        fullscreenDisplay = window.screen?.localizedName
        transitionInProgress = true
    }
    func windowWillExitFullScreen(_ notification: Notification) { transitionInProgress = true }

    func windowDidEnterFullScreen(_ notification: Notification) {
        transitionInProgress = false
        if pendingPlacement {
            pendingPlacement = false
            place(force: false)
        }
    }

    func windowDidExitFullScreen(_ notification: Notification) { finishExitingFullScreen() }

    private func finishExitingFullScreen() {
        fullscreenDisplay = nil
        transitionInProgress = false
        if pendingPlacement {
            pendingPlacement = false
            place(force: true)
        }
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) { finishExitingFullScreen() }
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        transitionInProgress = false
        pendingPlacement = false
    }

    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowDidEndLiveResize(_ notification: Notification) { saveFrame() }

    private func saveFrame() {
        guard !transitionInProgress, !window.styleMask.contains(.fullScreen),
              let name = window.screen?.localizedName, frames[name] != window.frame else { return }
        frames[name] = window.frame
        if let data = try? JSONEncoder().encode(frames) { try? data.write(to: framesURL, options: .atomic) }
    }

    func showSettings(pairing: Bool) {
        show()
        navigation?.cancel()
        navigation = Task { [weak self] in
            let result = "document.querySelector('[data-screen=settings]')"
            let script = """
                (() => {
                  if (!\(result)) document.querySelector('button[aria-label="Settings"]')?.click();
                  const target = \(pairing ? "document.querySelector('[data-section=ipad]')" : result);
                  if (!target) return false;
                  target.scrollIntoView({block: 'start'});
                  return true;
                })()
                """
            for _ in 0..<50 {
                guard !Task.isCancelled, let self else { return }
                if (try? await webView.evaluateJavaScript(script)) as? Bool == true { return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}

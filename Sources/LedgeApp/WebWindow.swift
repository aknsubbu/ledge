import AppKit
import WebKit

/// The settings window: the web UI's host view. The dashboard is shown only on the iPad.
@MainActor
final class WebWindow: NSObject, WKNavigationDelegate {
    private let window: NSWindow
    private let webView: WKWebView
    private let origin: URL
    private var navigation: Task<Void, Never>?

    init(url: URL) {
        origin = url
        webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = "Ledge"
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = .fullScreenNone
        window.contentMinSize = NSSize(width: 920, height: 600)
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.center()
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

    /// Shows the window on one settings page. The page registers `ledgeShowSection` once it has rendered.
    func show(section: String) {
        show()
        navigation?.cancel()
        navigation = Task { [weak self] in
            let script = "window.ledgeShowSection?.('\(section)') === true"
            for _ in 0..<50 {
                guard !Task.isCancelled, let self else { return }
                if (try? await webView.evaluateJavaScript(script)) as? Bool == true { return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}

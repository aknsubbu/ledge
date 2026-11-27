import AppKit
import WebKit

/// Plain window around a `WKWebView` showing the UI. Window chrome, display targeting and fullscreen are I5.
@MainActor
final class WebWindow {
    private let window: NSWindow
    private let webView: WKWebView

    init(url: URL) {
        webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1152, height: 792),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Ledge"
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.center()
        webView.load(URLRequest(url: url))
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

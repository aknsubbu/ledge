import AppKit
import Foundation
import Testing
@testable import LedgeMac

/// Real OS checks for N3, gated by `LEDGE_LIVE_TESTS=1`. Strictly read-only: never calls `setFrame` on any window.
@Suite struct WindowsLiveTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
    func testLiveIconIsPng64x64() throws {
        let resolver = WorkspaceAppResolver()
        let url = try #require(resolver.appURL(bundleId: "com.apple.finder"))
        let png = try #require(WorkspaceIconRenderer().pngData(forAppAt: url, pixels: 64))
        #expect(Array(png.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])
        let rep = try #require(NSBitmapImageRep(data: png))
        #expect(rep.pixelsWide == 64)
        #expect(rep.pixelsHigh == 64)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"))
    func testLiveWindowListReadOnly() {
        let screens = NSScreenProvider().screens()
        #expect(!screens.isEmpty)
        let windows = CGWindowListing().windows()
        let ax = AXWindowAccessor()
        // Exercise read-only title/fullscreen queries if trusted; never call setFrame.
        if ax.isTrusted, let first = windows.first(where: { $0.layer == 0 && $0.onScreen }) {
            _ = ax.title(of: first)
            _ = ax.isFullscreen(first)
        }
    }
}

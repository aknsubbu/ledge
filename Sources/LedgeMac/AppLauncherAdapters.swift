import AppKit
import Foundation

public protocol AppResolving: Sendable {
    func appURL(bundleId: String) -> URL?
}

public protocol AppOpening: Sendable {
    func open(_ url: URL) async throws
}

public protocol IconRendering: Sendable {
    func pngData(forAppAt url: URL, pixels: Int) -> Data?
}

public struct WorkspaceAppResolver: AppResolving {
    public init() {}

    public func appURL(bundleId: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
    }
}

public struct WorkspaceAppOpener: AppOpening {
    public init() {}

    public func open(_ url: URL) async throws {
        let config = NSWorkspace.OpenConfiguration()
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}

/// Renders app icons into an exact `pixels × pixels` PNG bitmap independent of display backing scale.
public struct WorkspaceIconRenderer: IconRendering {
    public init() {}

    public func pngData(forAppAt url: URL, pixels: Int) -> Data? {
        guard pixels > 0,
              let rep = NSBitmapImageRep(
                  bitmapDataPlanes: nil,
                  pixelsWide: pixels,
                  pixelsHigh: pixels,
                  bitsPerSample: 8,
                  samplesPerPixel: 4,
                  hasAlpha: true,
                  isPlanar: false,
                  colorSpaceName: .deviceRGB,
                  bytesPerRow: 0,
                  bitsPerPixel: 0
              ) else {
            return nil
        }
        rep.size = NSSize(width: pixels, height: pixels)

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.current = ctx

        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.draw(
            in: NSRect(x: 0, y: 0, width: pixels, height: pixels),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )
        ctx.flushGraphics()
        return rep.representation(using: .png, properties: [:])
    }
}

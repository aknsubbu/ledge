import AppKit
import CoreGraphics
import Foundation
import ImageIO
import LedgeCore
import ScreenCaptureKit
import UniformTypeIdentifiers
import Vision

public struct CaptureDisplayInventory: Sendable, Equatable {
    public var screens: [ScreenInfo]
    public var ledgeScreenIDs: Set<Int>

    public init(screens: [ScreenInfo], ledgeScreenIDs: Set<Int> = []) {
        self.screens = screens
        self.ledgeScreenIDs = ledgeScreenIDs
    }
}

public protocol ScreenGrabbing: Sendable {
    func preflight() -> Bool
    /// Shows the system prompt and adds Ledge to the Screen Recording list. The grant applies after a relaunch.
    func requestAccess()
    func displays() -> CaptureDisplayInventory
    func capturePNG(display: ScreenInfo?, excludingOwnWindows: Bool) async throws -> Data
}

public protocol TextRecognizing: Sendable {
    func recognize(png: Data) async throws -> String
}

public protocol CaptureSettingsReading: Sendable {
    func captureTarget() async -> String?
}

/// Real `ScreenCaptureKit` + `CGPreflightScreenCaptureAccess` adapter.
public struct ScreenCaptureKitGrabber: ScreenGrabbing {
    public init() {}

    public func preflight() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    public func requestAccess() {
        _ = CGRequestScreenCaptureAccess()
    }

    public func displays() -> CaptureDisplayInventory {
        let ownPid = ProcessInfo.processInfo.processIdentifier
        let screenList: [ScreenInfo] = onMain {
            let all = NSScreen.screens
            let primary = all.first
            return all.map { screen in
                let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                return ScreenInfo(
                    id: num?.intValue ?? 0,
                    name: screen.localizedName,
                    frame: screen.frame,
                    visibleFrame: screen.visibleFrame,
                    isMain: screen == primary
                )
            }
        }
        let primaryHeight = screenList.first(where: { $0.isMain })?.frame.height ?? screenList.first?.frame.height ?? 0
        var ledgeScreens = Set<Int>()
        if let windowList = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] {
            for entry in windowList {
                guard let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                      pid == ownPid,
                      let layer = entry[kCGWindowLayer as String] as? Int,
                      layer == 0,
                      let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                      let frame = CGRect(dictionaryRepresentation: boundsDict),
                      frame.width > 0, frame.height > 0 else {
                    continue
                }
                let center = CGPoint(x: frame.midX, y: frame.midY)
                if let match = screenList.first(where: { s in
                    let ax = CGRect(x: s.frame.minX, y: primaryHeight - s.frame.maxY, width: s.frame.width, height: s.frame.height)
                    return ax.contains(center)
                }) {
                    ledgeScreens.insert(match.id)
                }
            }
        }
        return CaptureDisplayInventory(screens: screenList, ledgeScreenIDs: ledgeScreens)
    }

    public func capturePNG(display: ScreenInfo?, excludingOwnWindows: Bool) async throws -> Data {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let scDisplay: SCDisplay?
        if let display {
            scDisplay = content.displays.first { Int($0.displayID) == display.id } ?? content.displays.first
        } else {
            scDisplay = content.displays.first
        }
        guard let targetDisplay = scDisplay else {
            throw LedgeError(code: .unavailable, message: "No display available to capture")
        }

        let ownPid = ProcessInfo.processInfo.processIdentifier
        let excluded = excludingOwnWindows
            ? content.windows.filter { $0.owningApplication?.processID == ownPid }
            : []
        let filter = SCContentFilter(display: targetDisplay, excludingWindows: excluded)

        let config = SCStreamConfiguration()
        if let mode = CGDisplayCopyDisplayMode(targetDisplay.displayID) {
            config.width = mode.pixelWidth
            config.height = mode.pixelHeight
        } else {
            config.width = targetDisplay.width
            config.height = targetDisplay.height
        }
        config.showsCursor = false

        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard let data = CFDataCreateMutable(nil, 0),
              let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw LedgeError(code: .internal, message: "Could not encode screenshot")
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw LedgeError(code: .internal, message: "Could not finalize screenshot")
        }
        return data as Data
    }

    private func onMain<T>(_ body: () -> T) -> T {
        if Thread.isMainThread { return body() }
        return DispatchQueue.main.sync(execute: body)
    }
}

/// Real Apple Vision OCR adapter (`VNRecognizeTextRequest` `.accurate` with language correction).
public struct VisionTextRecognizer: TextRecognizing {
    public init() {}

    public func recognize(png: Data) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(png as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw LedgeError(code: .internal, message: "Invalid image data")
            }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return lines.joined(separator: "\n")
        }.value
    }
}

import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics
import LedgeCore

/// Generates and holds the active pairing QR code PNG asset (`CIQRCodeGenerator`, error correction M, >= 512 px).
final class QRAssetProvider: @unchecked Sendable {
    private let lock = NSLock()
    private let context = CIContext()
    private var currentId: String?
    private var currentData: AssetData?

    func generate(id: String, payload: String) {
        guard let png = Self.renderPNG(payload: payload, context: context) else { return }
        let asset = AssetData(bytes: png, contentType: "image/png")
        lock.withLock {
            currentId = id
            currentData = asset
        }
    }

    func clear() {
        lock.withLock {
            currentId = nil
            currentData = nil
        }
    }

    func asset(for id: String) -> AssetData? {
        lock.withLock {
            guard currentId == id else { return nil }
            return currentData
        }
    }

    private static func renderPNG(payload: String, context: CIContext) -> Data? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent
        guard extent.width > 0 else { return nil }
        let scale = max(1, ceil(512.0 / extent.width))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale)).samplingNearest()
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return context.pngRepresentation(of: scaled, format: .RGBA8, colorSpace: colorSpace, options: [:])
    }
}

import Foundation
import LedgeProto

/// The checks every picture from the canvas passes, whether it is saved for Claude or put on the clipboard.
public enum CanvasPNG {
    public static let maxBytes = 10 * 1024 * 1024
    private static let signature: [UInt8] = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]

    public static func decode(_ base64: String, maxBytes: Int = CanvasPNG.maxBytes) throws -> Data {
        // Each complete group of four characters covers at most three decoded bytes.
        let maxGroups = maxBytes / 3 + (maxBytes % 3 == 0 ? 0 : 1)
        let byteCount = base64.utf8.count
        guard byteCount / 4 + (byteCount % 4 == 0 ? 0 : 1) <= maxGroups else {
            throw LedgeError(code: .badRequest, message: "canvas image is too large")
        }
        guard let bytes = Data(base64Encoded: base64) else {
            throw LedgeError(code: .badRequest, message: "invalid base64")
        }
        guard bytes.count <= maxBytes else {
            throw LedgeError(code: .badRequest, message: "canvas image is too large")
        }
        guard bytes.starts(with: signature) else {
            throw LedgeError(code: .badRequest, message: "canvas image is not a PNG")
        }
        return bytes
    }
}

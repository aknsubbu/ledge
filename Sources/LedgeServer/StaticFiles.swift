import Foundation
import Hummingbird
import NIOCore

/// Serves the built UI (`LEDGE_UI_DIR` or the bundled `Resources/ui`). Public; the policy decides who may fetch it.
struct StaticFiles: Sendable {
    let root: URL?

    func response(forRawPath rawPath: String) -> Response? {
        guard let root, let file = resolve(rawPath, under: root),
              let data = try? Data(contentsOf: file) else { return nil }
        var headers = HTTPFields()
        headers[.contentType] = Self.contentType(for: file.pathExtension)
        if file.pathExtension == "html" { headers[.cacheControl] = "no-store" }
        return Response(status: .ok, headers: headers, body: .init(byteBuffer: ByteBuffer(data: data)))
    }

    /// Rejects `..`, `.`, encoded slashes, NUL and anything that resolves (symlinks included) outside `root`.
    func resolve(_ rawPath: String, under root: URL) -> URL? {
        var parts: [String] = []
        for raw in rawPath.split(separator: "/", omittingEmptySubsequences: true) {
            guard let part = raw.removingPercentEncoding,
                  part != ".", part != "..", !part.contains("/"), !part.contains("\0") else { return nil }
            parts.append(part)
        }
        if parts.isEmpty { parts = ["index.html"] }
        let base = root.resolvingSymlinksInPath()
        var url = base
        for p in parts { url.appendPathComponent(p) }
        url = url.resolvingSymlinksInPath()
        guard url.path.hasPrefix(base.path + "/") else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
        return url
    }

    static func contentType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json", "map": return "application/json"
        case "webmanifest": return "application/manifest+json"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "ico": return "image/x-icon"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "txt": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }
}

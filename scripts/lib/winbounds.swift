import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2,
      let id = CGWindowID(CommandLine.arguments[1]),
      let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
      let window = windows.first(where: { $0[kCGWindowNumber as String] as? CGWindowID == id }),
      let rawBounds = window[kCGWindowBounds as String] as? [String: Any],
      let bounds = CGRect(dictionaryRepresentation: rawBounds as CFDictionary) else {
    fputs("Could not find the fixture window.\n", stderr)
    exit(1)
}

let values = ["x": bounds.minX, "y": bounds.minY, "w": bounds.width, "h": bounds.height]
let json = try JSONEncoder().encode(values)
print(String(decoding: json, as: UTF8.self))

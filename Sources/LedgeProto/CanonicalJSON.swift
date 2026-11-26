import Foundation

/// Canonical text for comparing two JSON documents regardless of key order or number spelling
/// (`12` and `12.0` compare equal). Used by the fixture round-trip tests.
public func canonicalJSON(_ data: Data) throws -> String {
    let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    let out = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes])
    return String(decoding: out, as: UTF8.self)
}

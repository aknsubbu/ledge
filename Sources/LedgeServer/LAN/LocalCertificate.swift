import Foundation
import Crypto
import SwiftASN1
import X509
import LedgeProto

/// Ledge's own HTTPS: a private authority signs one certificate for this Mac. The authority's key stays in memory
/// and is dropped with it, so nothing else can ever be signed and the iPad can safely trust the authority.
struct LocalCertificate {
    /// Apple refuses a server certificate valid for more than 825 days.
    static let lifetimeDays = 820

    let authorityDER: Data
    let certificateDER: Data
    let certificatePEM: String
    let keyPEM: String
    let notAfter: Date

    static func make(names: [String], addresses: [String], macName: String, now: Date) throws -> LocalCertificate {
        let notBefore = now.addingTimeInterval(-86_400)   // an iPad whose clock runs behind still accepts it
        let notAfter = notBefore.addingTimeInterval(Double(lifetimeDays) * 86_400)

        let authorityKey = Certificate.PrivateKey(P256.Signing.PrivateKey())
        // The day is part of the name, so the iPad's trust list shows which one is current.
        let day = ISO8601DateFormatter.string(from: now, timeZone: .current, formatOptions: [.withFullDate])
        let authorityName = try DistinguishedName { CommonName("Ledge on \(macName) (\(day))") }
        let authority = try Certificate(
            version: .v3, serialNumber: Certificate.SerialNumber(), publicKey: authorityKey.publicKey,
            notValidBefore: notBefore, notValidAfter: notAfter,
            issuer: authorityName, subject: authorityName, signatureAlgorithm: .ecdsaWithSHA256,
            extensions: try Certificate.Extensions {
                Critical(BasicConstraints.isCertificateAuthority(maxPathLength: 0))
                Critical(KeyUsage(keyCertSign: true))
            },
            issuerPrivateKey: authorityKey
        )

        let key = P256.Signing.PrivateKey()
        let alternativeNames = names.map { GeneralName.dnsName($0) }
            + addresses.compactMap { packed($0).map { GeneralName.ipAddress(ASN1OctetString(contentBytes: $0[...])) } }
        let leaf = try Certificate(
            version: .v3, serialNumber: Certificate.SerialNumber(), publicKey: Certificate.PublicKey(key.publicKey),
            notValidBefore: notBefore, notValidAfter: notAfter,
            issuer: authorityName, subject: try DistinguishedName { CommonName(names.first ?? macName) },
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: try Certificate.Extensions {
                Critical(BasicConstraints.notCertificateAuthority)
                Critical(KeyUsage(digitalSignature: true))
                try ExtendedKeyUsage([.serverAuth])
                SubjectAlternativeNames(alternativeNames)
            },
            issuerPrivateKey: authorityKey
        )

        return LocalCertificate(
            authorityDER: try der(authority),
            certificateDER: try der(leaf),
            certificatePEM: try leaf.serializeAsPEM().pemString,
            keyPEM: key.pemRepresentation,
            notAfter: notAfter
        )
    }

    private static func der(_ certificate: Certificate) throws -> Data {
        var serializer = DER.Serializer()
        try serializer.serialize(certificate)
        return Data(serializer.serializedBytes)
    }

    /// The four or sixteen bytes of an IP address; nil for anything else.
    private static func packed(_ address: String) -> [UInt8]? {
        var v4 = in_addr()
        if inet_pton(AF_INET, address, &v4) == 1 { return withUnsafeBytes(of: &v4) { Array($0) } }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, address, &v6) == 1 { return withUnsafeBytes(of: &v6) { Array($0) } }
        return nil
    }
}

/// The files of Ledge's own certificate. HTTPS is on exactly when they are there.
struct HTTPSStore {
    let directory: URL
    var certificate: URL { directory.appendingPathComponent("server.crt") }
    var key: URL { directory.appendingPathComponent("server.key") }
    /// What gets sent to the iPad: the authority, as a configuration profile.
    var profile: URL { directory.appendingPathComponent("Ledge.mobileconfig") }

    var paths: LanTLS? {
        let files = FileManager.default
        guard files.fileExists(atPath: certificate.path), files.fileExists(atPath: key.path) else { return nil }
        return LanTLS(certPath: certificate.path, keyPath: key.path)
    }

    func create(names: [String], addresses: [String], macName: String, now: Date) throws {
        let made = try LocalCertificate.make(names: names, addresses: addresses, macName: macName, now: now)
        remove()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try write(Data(made.keyPEM.utf8), to: key)
            try write(Data(made.certificatePEM.utf8), to: certificate)
            try write(try Self.profileData(authority: made.authorityDER, macName: macName), to: profile)
        } catch {
            remove()
            throw error
        }
    }

    func remove() {
        for file in [certificate, key, profile] { try? FileManager.default.removeItem(at: file) }
    }

    /// The name the certificate was made for and when it stops being accepted.
    func info() -> (name: String, expiresAt: Int)? {
        guard let pem = try? String(contentsOf: certificate, encoding: .utf8),
              let parsed = try? Certificate(pemEncoded: pem),
              let names = try? parsed.extensions.subjectAlternativeNames else { return nil }
        let first = names.lazy.compactMap { name -> String? in
            if case .dnsName(let dns) = name { return dns }
            return nil
        }.first
        guard let first else { return nil }
        return (first, Int(parsed.notValidAfter.timeIntervalSince1970))
    }

    /// Created owner-only, so the key is never readable by others, not even briefly.
    private func write(_ data: Data, to url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private static func profileData(authority: Data, macName: String) throws -> Data {
        let title = "Ledge on \(macName)"
        let profile: [String: Any] = [
            "PayloadType": "Configuration",
            "PayloadVersion": 1,
            "PayloadIdentifier": "dev.ledge.https",
            "PayloadUUID": UUID().uuidString,
            "PayloadDisplayName": title,
            "PayloadDescription": "Lets this iPad check that it is talking to your Mac.",
            "PayloadContent": [[
                "PayloadType": "com.apple.security.root",
                "PayloadVersion": 1,
                "PayloadIdentifier": "dev.ledge.https.authority",
                "PayloadUUID": UUID().uuidString,
                "PayloadDisplayName": title,
                "PayloadContent": authority,
            ] as [String: Any]],
        ]
        return try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }
}

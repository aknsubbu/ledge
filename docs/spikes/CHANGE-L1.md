# CHANGE-L1 — Support `spec.tls` via `HummingbirdTLS` in frozen `ListenerRegistry.swift`

**What:** Update `Sources/LedgeServer/ListenerRegistry.swift` (frozen after T0.3, index §2.2) so `ListenerRegistry.add(_ spec: ListenerSpec)` creates an HTTPS `Application` using `HummingbirdTLS` when `spec.tls != nil`, instead of unconditionally throwing `LedgeError(code: .unsupported, message: "TLS listeners are not implemented yet")`.

**Why:** `Package.swift` already links `HummingbirdTLS` into `LedgeServer`, and `ListenerSpec` already exposes `tls: TLSConfig?`. However, `ListenerRegistry.swift` line 84 currently rejects `spec.tls != nil` with `.unsupported`. All non-TLS LAN functionality and tests (`LANInterfaceSelectorTests`, `LANPairingTests`, `LANDeviceStoreTests`, `LANAuthTests`, `LANRedactionTests`, `LANServiceTests`, `LANRevokeStreamTests`, `LANTLSTests.testUnreadableTLSPathsRefuseToStart`, and `LANTLSTests.testValidTLSBuildsHTTPSSpecAndUrls`) compile and pass without modifying frozen files, while `LANTLSTests.testHTTPSHandshakeOnLoopback` (and live HTTPS LAN listeners in `LANService`) require `ListenerRegistry.add` to serve TLS.

**Proposed diff to `Sources/LedgeServer/ListenerRegistry.swift`:**
1. Add `import HummingbirdTLS` (which publicly re-exports `NIOSSL`).
2. Replace line 84 (`guard spec.tls == nil else { throw LedgeError(code: .unsupported, message: "TLS listeners are not implemented yet") }`) with:
```swift
let server: HTTPServerBuilder
if let tls = spec.tls {
    do {
        let certs = try NIOSSLCertificate.fromPEMFile(tls.certPath).map { NIOSSLCertificateSource.certificate($0) }
        let key = try NIOSSLPrivateKey(file: tls.keyPath, format: .pem)
        let tlsConfig = TLSConfiguration.makeServerConfiguration(
            certificateChain: certs,
            privateKey: .privateKey(key)
        )
        server = try .tls(.http1(), tlsConfiguration: tlsConfig)
    } catch {
        throw LedgeError(code: .unavailable, message: "TLS certificate unreadable")
    }
} else {
    server = .http1()
}
```
3. Pass `server: server` to `Application(router: router, server: server, configuration: ..., onServerRunning: ..., logger: hbLogger)`.

**Fixtures:** Self-signed loopback fixtures are already added at `Tests/LedgeServerTests/Fixtures/tls/{cert.pem,key.pem}` and exercised by `LANTLSTests.testHTTPSHandshakeOnLoopback`.

**Blocking?** Yes, for `LANTLSTests.testHTTPSHandshakeOnLoopback` and live HTTPS LAN listeners. All non-TLS LAN tests are green.

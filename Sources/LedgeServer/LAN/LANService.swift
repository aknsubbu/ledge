import Foundation
import SystemConfiguration
import Hummingbird
import HummingbirdTLS
import LedgeProto
import LedgeCore

/// Manages LAN listener lifecycles, pairing offers, paired devices, and the `lan` slice.
public final class LANService: LedgeService, @unchecked Sendable {
    public let name = "lan"

    private let registry: (any ListenerManaging)?
    private let interfaces: any InterfaceEnumerating
    private let path: any PathMonitoring
    private let clock: LedgeClock
    private let hostname: @Sendable () -> String
    private let uiDir: URL?
    private let policy: LANPolicy
    private let failureFloor: Duration
    private let share: @Sendable (URL) async throws -> Void

    private let coordinator: LANCoordinator

    /// Preserves T0.3's zero-argument init for `Composition.swift`.
    public convenience init() {
        self.init(registry: nil)
    }

    public init(
        registry: (any ListenerManaging)? = nil,
        interfaces: any InterfaceEnumerating = SystemInterfaces(),
        path: any PathMonitoring = NWPathMonitorAdapter(),
        clock: LedgeClock = SystemClock(),
        hostname: @escaping @Sendable () -> String = { LANService.localHostName() },
        uiDir: URL? = nil,
        policy: LANPolicy = .current,
        failureFloor: Duration = .milliseconds(150),
        share: @escaping @Sendable (URL) async throws -> Void = { _ in }
    ) {
        self.share = share
        self.registry = registry
        self.interfaces = interfaces
        self.path = path
        self.clock = clock
        self.hostname = hostname
        self.uiDir = uiDir ?? ServerConfig.fromEnvironment(
            bundledUI: Bundle.main.resourceURL?.appendingPathComponent("ui", isDirectory: true)
        ).uiDir
        self.policy = policy
        self.failureFloor = failureFloor
        self.coordinator = LANCoordinator(
            registry: registry,
            interfaces: interfaces,
            path: path,
            clock: clock,
            hostname: hostname,
            uiDir: self.uiDir,
            policy: policy,
            failureFloor: failureFloor,
            share: share
        )
    }

    public func start(hub: Hub) async {
        await coordinator.start(hub: hub)
    }

    public func stop() async {
        await coordinator.stop()
    }

    public func handle(action: String, params: Data) async throws -> Data? {
        try await coordinator.handle(action: action, params: params)
    }

    func redeemForTesting(code: String, ip: String, deviceName: String) async throws -> Device {
        try await coordinator.redeemForTesting(code: code, ip: ip, deviceName: deviceName)
    }

    public static func localHostName() -> String {
        if let name = SCDynamicStoreCopyLocalHostName(nil) as String?, !name.isEmpty {
            return name
        }
        let host = ProcessInfo.processInfo.hostName
        if host.hasSuffix(".local") {
            return String(host.dropLast(".local".count))
        }
        return host
    }
}

private final class DynamicAuthState: @unchecked Sendable {
    private let lock = NSLock()
    private var _addresses: [String] = []
    private var _hostnames: [String] = []
    private var _blockedActions: Set<String> = []

    var addresses: [String] { lock.withLock { _addresses } }
    var hostnames: [String] { lock.withLock { _hostnames } }
    var blockedActions: Set<String> { lock.withLock { _blockedActions } }

    func update(addresses: [String], hostnames: [String], blockedActions: Set<String>) {
        lock.withLock {
            _addresses = addresses
            _hostnames = hostnames
            _blockedActions = blockedActions
        }
    }
}

private actor LANCoordinator {
    private let registry: (any ListenerManaging)?
    private let interfaces: any InterfaceEnumerating
    private let path: any PathMonitoring
    private let clock: LedgeClock
    private let hostname: @Sendable () -> String
    private let uiDir: URL?
    private let policy: LANPolicy
    private let failureFloor: Duration
    private let share: @Sendable (URL) async throws -> Void
    /// Ledge's own certificate; nil until started.
    private var https: HTTPSStore?

    private let authState = DynamicAuthState()
    private let qrProvider = QRAssetProvider()

    private var hub: Hub?
    private var devices: DeviceStore?
    private var pairing: PairingManager?
    private var settingsTask: Task<Void, Never>?
    private var pathTask: Task<Void, Never>?

    private var currentSettings: SettingsSlice = .defaults
    private var activeListeners: [String: String] = [:] // listenerId -> bound IP address
    private var activePort: Int?
    private var activeTLS: LanTLS?
    private var activePairingMeta: (code: String, qrAssetId: String)?

    init(
        registry: (any ListenerManaging)?,
        interfaces: any InterfaceEnumerating,
        path: any PathMonitoring,
        clock: LedgeClock,
        hostname: @escaping @Sendable () -> String,
        uiDir: URL?,
        policy: LANPolicy,
        failureFloor: Duration,
        share: @escaping @Sendable (URL) async throws -> Void
    ) {
        self.share = share
        self.registry = registry
        self.interfaces = interfaces
        self.path = path
        self.clock = clock
        self.hostname = hostname
        self.uiDir = uiDir
        self.policy = policy
        self.failureFloor = failureFloor
    }

    func start(hub: Hub) async {
        self.hub = hub
        let reg = self.registry
        let store = DeviceStore(
            file: hub.paths.appSupport.appendingPathComponent("devices.json"),
            clock: clock,
            onRevoke: { deviceId in
                Task {
                    await reg?.revokeStreams(deviceId: deviceId)
                }
            }
        )
        self.devices = store
        self.pairing = PairingManager(clock: clock, devices: store, failureFloor: failureFloor)
        self.https = HTTPSStore(directory: hub.paths.appSupport.appendingPathComponent("tls", isDirectory: true))

        let qr = self.qrProvider
        await hub.registerAsset(kind: "qr") { id in
            qr.asset(for: id)
        }

        let initial = await hub.settings()
        self.currentSettings = initial
        await reconcile(settings: initial)

        let settingsStream = await hub.settingsChanges()
        settingsTask = Task { [weak self] in
            for await next in settingsStream {
                guard !Task.isCancelled else { return }
                await self?.onSettingsChange(next)
            }
        }

        let pathStream = path.changes()
        pathTask = Task { [weak self] in
            for await _ in pathStream {
                guard !Task.isCancelled else { return }
                await self?.onPathChange()
            }
        }
    }

    func stop() async {
        settingsTask?.cancel()
        pathTask?.cancel()
        settingsTask = nil
        pathTask = nil
        await removeAllListeners()
        await pairing?.cancel()
        activePairingMeta = nil
        qrProvider.clear()
    }

    private func onSettingsChange(_ next: SettingsSlice) async {
        currentSettings = next
        await reconcile(settings: next)
    }

    private func onPathChange() async {
        await reconcile(settings: currentSettings)
    }

    func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "lan.pairing.start":
            guard let pairing else {
                throw LedgeError(code: .unavailable, message: "LAN service not started")
            }
            guard currentSettings.ui.mode != .window, !activeListeners.isEmpty else {
                throw LedgeError(code: .invalidState, message: "LAN mode is disabled")
            }
            let req = try decodeParams(LanPairingStartParams.self, from: params)
            let offer = await pairing.start(scope: req.scope)
            let qrAssetId = "pair-\(offer.code)"
            let urls = buildURLs(
                port: activePort ?? currentSettings.lan.port,
                tls: activeTLS != nil,
                addresses: orderedActiveAddresses()
            )
            let scheme = activeTLS != nil ? "https" : "http"
            let base = urls.first ?? "\(scheme)://127.0.0.1:\(activePort ?? currentSettings.lan.port)"
            let pairURL = "\(base)/pair?c=\(offer.code)"
            qrProvider.generate(id: qrAssetId, payload: pairURL)
            activePairingMeta = (offer.code, qrAssetId)
            await publishCurrentSlice()

            let res = LanPairingStartResult(
                code: offer.code,
                url: pairURL,
                expiresAt: Int(offer.expiresAt.timeIntervalSince1970),
                qrAssetId: qrAssetId
            )
            return try JSONEncoder().encode(res)

        case "lan.pairing.cancel":
            await pairing?.cancel()
            activePairingMeta = nil
            qrProvider.clear()
            await publishCurrentSlice()
            return Data("{}".utf8)

        case "lan.device.revoke":
            guard let devices else {
                throw LedgeError(code: .unavailable, message: "LAN service not started")
            }
            let req = try decodeParams(LanDeviceRevokeParams.self, from: params)
            try devices.revoke(id: req.id)
            await registry?.revokeStreams(deviceId: req.id)
            await publishCurrentSlice()
            return Data("{}".utf8)

        case "lan.https.enable":
            guard let https else {
                throw LedgeError(code: .unavailable, message: "LAN service not started")
            }
            guard currentSettings.lan.tls == nil else {
                throw LedgeError(code: .invalidState, message: "HTTPS already uses your own certificate")
            }
            guard https.paths == nil else {
                throw LedgeError(code: .invalidState, message: "HTTPS is already on")
            }
            let mac = hostname().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !mac.isEmpty else {
                throw LedgeError(code: .unavailable, message: "This Mac has no local network name")
            }
            do {
                try https.create(
                    names: ["\(mac).local"] + currentSettings.lan.hostnames,
                    addresses: InterfaceSelector.eligible(interfaces.current()).map(\.address),
                    macName: mac,
                    now: clock.now()
                )
            } catch {
                throw LedgeError(code: .internal, message: "Could not make the certificate")
            }
            // Their sign-ins were made over plain HTTP, so they pair again over HTTPS.
            do {
                try await signOutEveryDevice()
            } catch {
                https.remove()
                await reconcile(settings: currentSettings)
                throw error
            }
            await reconcile(settings: currentSettings)
            return Data("{}".utf8)

        case "lan.https.disable":
            guard let https, https.paths != nil else {
                throw LedgeError(code: .invalidState, message: "HTTPS is not on")
            }
            // A sign-in made over HTTPS is not sent over HTTP, so these could not connect again anyway.
            do {
                try await signOutEveryDevice()
            } catch {
                await publishCurrentSlice()
                throw error
            }
            https.remove()
            await reconcile(settings: currentSettings)
            return Data("{}".utf8)

        case "lan.https.share":
            guard let https, https.paths != nil else {
                throw LedgeError(code: .invalidState, message: "HTTPS is not on")
            }
            try await share(https.profile)
            return Data("{}".utf8)

        case "lan.device.rename":
            guard let devices else {
                throw LedgeError(code: .unavailable, message: "LAN service not started")
            }
            let req = try decodeParams(LanDeviceRenameParams.self, from: params)
            try devices.rename(id: req.id, name: req.name)
            await publishCurrentSlice()
            return Data("{}".utf8)

        default:
            return nil
        }
    }

    private func signOutEveryDevice() async throws {
        await pairing?.cancel()
        activePairingMeta = nil
        qrProvider.clear()
        for id in try devices?.revokeAll() ?? [] {
            await registry?.revokeStreams(deviceId: id)
        }
    }

    /// Your own certificate paths come first; otherwise the one Ledge made, if it has.
    private func tls(for settings: SettingsSlice) -> LanTLS? {
        settings.lan.tls ?? https?.paths
    }

    func redeemForTesting(code: String, ip: String, deviceName: String) async throws -> Device {
        guard let pairing else {
            throw LedgeError(code: .unavailable, message: "LAN service not started")
        }
        let (device, _) = try await pairing.redeem(code: code, ip: ip, deviceName: deviceName, overHTTPS: activeTLS != nil)
        await onPairedSuccess()
        return device
    }

    private func onPairedSuccess() async {
        activePairingMeta = nil
        qrProvider.clear()
        await publishCurrentSlice()
    }

    private func onOfferMaybeInvalidated() async {
        if await pairing?.active == nil {
            activePairingMeta = nil
            qrProvider.clear()
            await publishCurrentSlice()
        }
    }

    private func reconcile(settings: SettingsSlice) async {
        let localHost = hostname().trimmingCharacters(in: .whitespacesAndNewlines)
        var allowedHostnames = settings.lan.hostnames
        if !localHost.isEmpty {
            allowedHostnames.append("\(localHost).local")
        }

        if settings.ui.mode == .window {
            await removeAllListeners()
            await pairing?.cancel()
            activePairingMeta = nil
            qrProvider.clear()
            authState.update(addresses: [], hostnames: allowedHostnames, blockedActions: Set(settings.lan.blockedActions))
            await publishOKSlice(enabled: false, port: settings.lan.port, tls: tls(for: settings) != nil, urls: [])
            return
        }

        if let tls = tls(for: settings), !Self.isReadableTLS(tls) {
            await removeAllListeners()
            await pairing?.cancel()
            activePairingMeta = nil
            qrProvider.clear()
            authState.update(addresses: [], hostnames: allowedHostnames, blockedActions: Set(settings.lan.blockedActions))
            await hub?.publish("lan", status: .unavailable, message: "TLS certificate unreadable", data: Optional<LanSlice>.none)
            return
        }

        let eligible = Self.deduplicated(InterfaceSelector.eligible(interfaces.current()))
        if eligible.isEmpty {
            await removeAllListeners()
            authState.update(addresses: [], hostnames: allowedHostnames, blockedActions: Set(settings.lan.blockedActions))
            await hub?.publish("lan", status: .unavailable, message: "No private network interface to bind", data: Optional<LanSlice>.none)
            return
        }

        let desiredPort = settings.lan.port
        let desiredTLS = tls(for: settings)
        let needsRebindAll = (activePort != nil && activePort != desiredPort) || (activeTLS != desiredTLS)
        if needsRebindAll {
            await removeAllListeners()
        }

        let desiredMap = Dictionary(uniqueKeysWithValues: eligible.map { ("lan-\($0.address)", $0.address) })
        for id in Array(activeListeners.keys) where desiredMap[id] == nil {
            await registry?.remove(id)
            activeListeners.removeValue(forKey: id)
        }

        let addresses = eligible.map(\.address)
        authState.update(addresses: addresses, hostnames: allowedHostnames, blockedActions: Set(settings.lan.blockedActions))

        var effectivePort = activePort ?? desiredPort
        let allowList = HostAllowList(
            port: desiredPort,
            addresses: { [authState] in authState.addresses },
            hostnames: { [authState] in authState.hostnames }
        )

        if let devices, let pairing {
            let tlsEnabled = desiredTLS != nil
            let tlsSpec = desiredTLS.map { TLSConfig(certPath: $0.certPath, keyPath: $0.keyPath) }
            let auth = PairedDeviceAuth(
                devices: devices,
                hosts: allowList,
                clock: clock,
                tls: tlsEnabled,
                policy: policy,
                blockedActions: { [authState] in authState.blockedActions }
            )

            for iface in eligible {
                let id = "lan-\(iface.address)"
                if activeListeners[id] != nil { continue }
                let spec = ListenerSpec(
                    id: id,
                    bind: .hostname(iface.address, port: desiredPort),
                    auth: auth,
                    extraRoutes: { [weak self] router in
                        LANRoutes.mount(
                            on: router,
                            uiDir: self?.uiDir,
                            pairing: pairing,
                            tls: tlsEnabled,
                            policy: self?.policy ?? .current,
                            onPaired: { [weak self] in await self?.onPairedSuccess() },
                            onOfferChanged: { [weak self] in await self?.onOfferMaybeInvalidated() }
                        )
                    },
                    tls: tlsSpec
                )
                if let registry {
                    do {
                        let bound = try await registry.add(spec)
                        if bound > 0 { effectivePort = bound }
                        activeListeners[id] = iface.address
                    } catch {
                        await removeAllListeners()
                        await hub?.publish("lan", status: .unavailable, message: "LAN listener failed to start", data: Optional<LanSlice>.none)
                        return
                    }
                } else {
                    activeListeners[id] = iface.address
                }
            }
        }

        activePort = desiredPort
        activeTLS = desiredTLS
        let urls = buildURLs(port: effectivePort, tls: desiredTLS != nil, addresses: addresses)
        await publishOKSlice(enabled: true, port: effectivePort, tls: desiredTLS != nil, urls: urls)
    }

    private func removeAllListeners() async {
        for id in Array(activeListeners.keys) {
            await registry?.remove(id)
        }
        activeListeners.removeAll()
        activePort = nil
        activeTLS = nil
        await registry?.closeStreams { principal in
            if case .device = principal { return true }
            return false
        }
    }

    private func publishCurrentSlice() async {
        let enabled = currentSettings.ui.mode != .window && !activeListeners.isEmpty
        let port = activePort ?? currentSettings.lan.port
        let tls = activeTLS != nil
        let urls = enabled ? buildURLs(port: port, tls: tls, addresses: orderedActiveAddresses()) : []
        await publishOKSlice(enabled: enabled, port: port, tls: tls, urls: urls)
    }

    private func publishOKSlice(enabled: Bool, port: Int, tls: Bool, urls: [String]) async {
        let scheme = tls ? "https" : "http"
        let base = urls.first ?? "\(scheme)://127.0.0.1:\(port)"
        var pairingPayload: LanPairing?
        if enabled, let offer = await pairing?.active {
            let qrId = activePairingMeta?.code == offer.code ? activePairingMeta!.qrAssetId : "pair-\(offer.code)"
            pairingPayload = LanPairing(
                code: offer.code,
                expiresAt: Int(offer.expiresAt.timeIntervalSince1970),
                scope: offer.scope,
                url: "\(base)/pair?c=\(offer.code)",
                qrAssetId: qrId
            )
        } else {
            activePairingMeta = nil
            qrProvider.clear()
        }

        let deviceList = (devices?.all ?? []).map {
            LanDevice(
                id: $0.id,
                name: $0.name,
                scope: $0.scope,
                pairedAt: $0.pairedAt,
                lastSeenAt: $0.lastSeenAt,
                lastIp: $0.lastIp
            )
        }

        let made = currentSettings.lan.tls == nil && https?.paths != nil ? https?.info() : nil
        let slice = LanSlice(
            enabled: enabled,
            port: port,
            urls: urls,
            tls: tls,
            pairing: pairingPayload,
            devices: deviceList,
            certificate: made.map { LanCertificate(name: $0.name, expiresAt: $0.expiresAt) }
        )
        await hub?.publish("lan", status: .ok, message: nil, data: slice)
    }

    private func orderedActiveAddresses() -> [String] {
        let eligible = Self.deduplicated(InterfaceSelector.eligible(interfaces.current()))
        let activeSet = Set(activeListeners.values)
        return eligible.map(\.address).filter { activeSet.contains($0) }
    }

    private func buildURLs(port: Int, tls: Bool, addresses: [String]) -> [String] {
        let scheme = tls ? "https" : "http"
        let ipURLs = addresses.map { addr -> String in
            let host = addr.contains(":") ? "[\(addr)]" : addr
            return "\(scheme)://\(host):\(port)"
        }
        let localHost = hostname().trimmingCharacters(in: .whitespacesAndNewlines)
        let hostURL = localHost.isEmpty ? nil : "\(scheme)://\(localHost).local:\(port)"

        // Ledge's own certificate cannot be reissued, so only the name is offered: an address can change under it.
        if tls, currentSettings.lan.tls == nil, https?.paths != nil, let hostURL { return [hostURL] }

        switch policy.pairingHost {
        case .hostnameThenIP:
            return ([hostURL].compactMap { $0 }) + ipURLs
        case .ip:
            return ipURLs + ([hostURL].compactMap { $0 })
        }
    }

    private static func deduplicated(_ list: [LANInterface]) -> [LANInterface] {
        var seen = Set<String>()
        var out: [LANInterface] = []
        for iface in list where seen.insert(iface.address).inserted {
            out.append(iface)
        }
        return out
    }

    private static func isReadableTLS(_ tls: LanTLS) -> Bool {
        guard !tls.certPath.isEmpty, !tls.keyPath.isEmpty else { return false }
        let fm = FileManager.default
        guard fm.isReadableFile(atPath: tls.certPath), fm.isReadableFile(atPath: tls.keyPath) else { return false }
        guard let certBytes = try? Data(contentsOf: URL(fileURLWithPath: tls.certPath)),
              let keyBytes = try? Data(contentsOf: URL(fileURLWithPath: tls.keyPath)),
              !certBytes.isEmpty, !keyBytes.isEmpty else {
            return false
        }
        do {
            _ = try NIOSSLCertificate(bytes: Array(certBytes), format: .pem)
            _ = try NIOSSLPrivateKey(bytes: Array(keyBytes), format: .pem)
            return true
        } catch {
            return false
        }
    }

    private func decodeParams<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
    }
}

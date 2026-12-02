import Foundation
import LedgeCore
import LedgeProto

/// Serves cached 64×64 PNG app icons via `/api/assets/icon/<bundleId>` and handles `app.launch`.
public final class AppLauncherService: LedgeService {
    public let name = "app-launcher"
    private let engine: AppLauncherEngine

    public convenience init() {
        self.init(
            resolver: WorkspaceAppResolver(),
            opener: WorkspaceAppOpener(),
            renderer: WorkspaceIconRenderer()
        )
    }

    public init(resolver: AppResolving, opener: AppOpening, renderer: IconRendering) {
        self.engine = AppLauncherEngine(resolver: resolver, opener: opener, renderer: renderer)
    }

    public func start(hub: Hub) async { await engine.start(hub: hub) }
    public func stop() async { await engine.stop() }
    public func handle(action: String, params: Data) async throws -> Data? {
        try await engine.handle(action: action, params: params)
    }
}

private actor AppLauncherEngine {
    private static let iconPixels = 64
    private static let cacheCapacity = 64

    private let resolver: AppResolving
    private let opener: AppOpening
    private let renderer: IconRendering

    private var cache: [String: Data] = [:]
    private var lruOrder: [String] = []

    init(resolver: AppResolving, opener: AppOpening, renderer: IconRendering) {
        self.resolver = resolver
        self.opener = opener
        self.renderer = renderer
    }

    func start(hub: Hub) async {
        await hub.registerAsset(kind: "icon") { [weak self] id in
            await self?.iconAsset(id: id)
        }
    }

    func stop() {
        cache.removeAll()
        lruOrder.removeAll()
    }

    func handle(action: String, params: Data) async throws -> Data? {
        guard action == "app.launch" else { return nil }
        let p: AppLaunchParams
        do { p = try JSONDecoder().decode(AppLaunchParams.self, from: params) } catch {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
        guard !p.bundleId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LedgeError(code: .badRequest, message: "bundleId must not be empty")
        }
        guard let url = resolver.appURL(bundleId: p.bundleId) else {
            throw LedgeError(code: .notFound, message: "Application not found")
        }
        do {
            try await opener.open(url)
        } catch let e as LedgeError {
            throw e
        } catch {
            throw LedgeError(code: .internal, message: "Could not launch application")
        }
        return Data("{}".utf8)
    }

    func iconAsset(id: String) -> AssetData? {
        guard Self.isSafeBundleId(id) else { return nil }
        if let cached = cache[id] {
            touchLRU(id)
            return AssetData(bytes: cached, contentType: "image/png")
        }
        guard let url = resolver.appURL(bundleId: id),
              let png = renderer.pngData(forAppAt: url, pixels: Self.iconPixels) else {
            return nil
        }
        insertCache(id: id, data: png)
        return AssetData(bytes: png, contentType: "image/png")
    }

    private func touchLRU(_ id: String) {
        if let idx = lruOrder.firstIndex(of: id) {
            lruOrder.remove(at: idx)
        }
        lruOrder.append(id)
    }

    private func insertCache(id: String, data: Data) {
        cache[id] = data
        touchLRU(id)
        while lruOrder.count > Self.cacheCapacity {
            let evicted = lruOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
    }

    private static func isSafeBundleId(_ s: String) -> Bool {
        !s.isEmpty && s != "." && s != ".." && s.utf8.allSatisfy {
            ($0 >= 0x30 && $0 <= 0x39)
                || ($0 >= 0x41 && $0 <= 0x5A)
                || ($0 >= 0x61 && $0 <= 0x7A)
                || $0 == 0x2E || $0 == 0x5F || $0 == 0x2D
        }
    }
}

import CryptoKit
import Foundation
import LedgeCore
import LedgeProto

/// Publishes the `media` slice, serves `/api/assets/artwork/<rev>`, and handles `media.command`.
public final class MediaService: LedgeService {
    public let name = "media"
    private let engine: MediaEngine

    public convenience init() {
        var list: [NowPlayingProviding] = []
        if MediaFeatureFlags.adapterEnabled {
            list.append(AdapterProvider())
        }
        list.append(AppleScriptProvider())
        self.init(providers: list, clock: SystemClock())
    }

    public init(providers: [NowPlayingProviding], clock: LedgeClock) {
        self.engine = MediaEngine(providers: providers, clock: clock)
    }

    public func start(hub: Hub) async {
        await engine.start(hub: hub)
    }

    public func stop() async {
        await engine.stop()
    }

    public func handle(action: String, params: Data) async throws -> Data? {
        try await engine.handle(action: action, params: params)
    }
}

private actor MediaEngine {
    private enum PublishedKind: Equatable {
        case loading
        case active
        case stopped
        case denied(String)
        case unavailable
    }

    private let providers: [NowPlayingProviding]
    private let clock: LedgeClock

    private var hub: Hub?
    private var running = false
    private var tasks: [Task<Void, Never>] = []
    private var latestByProvider: [Int: NowPlaying?] = [:]
    private var activeProviderIndex: Int?
    private var fallbacksResting = false
    private var lastPublishedNowPlaying: NowPlaying?
    private var lastPublishedKind: PublishedKind = .loading

    private var artworkRevCounter: Int = 0
    private var lastArtworkDigest: SHA256.Digest?
    private var currentArtworkRev: String?
    private var currentArtworkBytes: Data?
    private var currentArtworkMime: String = "image/jpeg"

    init(providers: [NowPlayingProviding], clock: LedgeClock) {
        self.providers = providers
        self.clock = clock
    }

    func start(hub: Hub) async {
        guard !running else { return }
        running = true
        self.hub = hub
        await hub.publish("media", status: .loading, message: nil, data: Optional<MediaSlice>.none)
        await hub.registerAsset(kind: "artwork") { [weak self] id in
            await self?.artworkAsset(id: id)
        }

        var spawned: [Task<Void, Never>] = []
        for (index, provider) in providers.enumerated() {
            let stream = provider.updates
            let task = Task { [weak self] in
                for await item in stream {
                    if Task.isCancelled { break }
                    await self?.handleUpdate(index: index, item: item)
                }
            }
            spawned.append(task)
            spawned.append(Task { await provider.start() })
        }
        spawned.append(Task { [weak self] in
            await self?.recomputeAndPublish()
        })
        tasks = spawned
    }

    func stop() async {
        running = false
        for t in tasks { t.cancel() }
        tasks = []
        for provider in providers {
            await provider.stop()
        }
        latestByProvider.removeAll()
        activeProviderIndex = nil
        fallbacksResting = false
        lastPublishedNowPlaying = nil
        lastPublishedKind = .loading
        clearArtwork()
    }

    func handle(action: String, params: Data) async throws -> Data? {
        guard action == "media.command" else { return nil }
        let p: MediaCommandParams
        do {
            p = try JSONDecoder().decode(MediaCommandParams.self, from: params)
        } catch {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }

        guard let idx = activeProviderIndex, idx < providers.count, let current = lastPublishedNowPlaying else {
            if let denied = await firstDenialMessage() {
                throw LedgeError(code: .denied, message: denied)
            }
            throw LedgeError(code: .unavailable, message: "No active media player")
        }

        try await providers[idx].send(p.cmd, current: current)
        return Data("{}".utf8)
    }

    private func handleUpdate(index: Int, item: NowPlaying?) async {
        guard running else { return }
        latestByProvider[index] = item
        await recomputeAndPublish()
        await restFallbacksWhileAdapterServes()
    }

    /// Called after publishing, so the suspension here cannot let an older update overwrite a newer one.
    private func restFallbacksWhileAdapterServes() async {
        guard running else { return }
        let adapterServes = lastPublishedNowPlaying?.source == .adapter
        guard adapterServes != fallbacksResting else { return }
        fallbacksResting = adapterServes
        for (index, provider) in providers.enumerated() where !(adapterServes && index == activeProviderIndex) {
            await provider.setStandby(adapterServes)
        }
    }

    private func recomputeAndPublish() async {
        guard running, let hub else { return }

        var adapterCandidate: (index: Int, item: NowPlaying)?
        var scriptCandidate: (index: Int, item: NowPlaying)?

        for (index, _) in providers.enumerated() {
            guard let maybeItem = latestByProvider[index], let item = maybeItem else { continue }
            switch item.source {
            case .adapter:
                if adapterCandidate == nil || (adapterCandidate?.item.title == nil && item.title != nil) {
                    adapterCandidate = (index, item)
                }
            case .appleScript:
                if scriptCandidate == nil || (scriptCandidate?.item.title == nil && item.title != nil) {
                    scriptCandidate = (index, item)
                }
            }
        }

        let merged = MediaMerge.merge(adapter: adapterCandidate?.item, script: scriptCandidate?.item)
        let now = clock.now()

        if let merged {
            if merged.source == .adapter {
                activeProviderIndex = adapterCandidate?.index
            } else {
                activeProviderIndex = scriptCandidate?.index
            }

            let shouldPublish = lastPublishedKind != .active
                || MediaMerge.shouldPublish(previous: lastPublishedNowPlaying, next: merged, now: now)
            guard shouldPublish else { return }

            updateArtwork(from: merged)
            let slice = MediaSlice(
                state: merged.state,
                app: merged.app,
                title: merged.title,
                artist: merged.artist,
                album: merged.album,
                elapsed: MediaMerge.normalizedElapsed(for: merged, at: now),
                duration: merged.duration,
                shuffle: merged.shuffle,
                repeat: merged.repeatMode,
                artworkRev: currentArtworkRev,
                can: merged.can
            )
            lastPublishedNowPlaying = merged
            lastPublishedKind = .active
            await hub.publish("media", status: .ok, message: nil, data: slice)
            return
        }

        activeProviderIndex = nil
        lastPublishedNowPlaying = nil
        clearArtwork()

        if let denial = await firstDenialMessage() {
            let kind: PublishedKind = .denied(denial)
            if lastPublishedKind != kind {
                lastPublishedKind = kind
                await hub.publish("media", status: .denied, message: denial, data: Optional<MediaSlice>.none)
            }
            return
        }

        if providers.contains(where: \.isAvailable) {
            if lastPublishedKind != .stopped {
                lastPublishedKind = .stopped
                await hub.publish("media", status: .ok, message: nil, data: MediaSlice(state: .stopped))
            }
        } else {
            if lastPublishedKind != .unavailable {
                lastPublishedKind = .unavailable
                await hub.publish("media", status: .unavailable, message: "No supported player", data: Optional<MediaSlice>.none)
            }
        }
    }

    private func firstDenialMessage() async -> String? {
        for provider in providers {
            if let msg = await provider.denialMessage {
                return msg
            }
        }
        return nil
    }

    private func updateArtwork(from item: NowPlaying) {
        guard let bytes = item.artwork, !bytes.isEmpty else {
            clearArtwork()
            return
        }
        let digest = SHA256.hash(data: bytes)
        if digest != lastArtworkDigest {
            artworkRevCounter += 1
            lastArtworkDigest = digest
        }
        currentArtworkRev = String(artworkRevCounter)
        currentArtworkBytes = bytes
        currentArtworkMime = (item.artworkMime?.isEmpty == false) ? item.artworkMime! : "image/jpeg"
    }

    private func clearArtwork() {
        currentArtworkRev = nil
        currentArtworkBytes = nil
        currentArtworkMime = "image/jpeg"
    }

    private func artworkAsset(id: String) -> AssetData? {
        guard let rev = currentArtworkRev, id == rev, let bytes = currentArtworkBytes else {
            return nil
        }
        return AssetData(bytes: bytes, contentType: currentArtworkMime)
    }
}

import Foundation
import LedgeProto

/// Frozen service signature (index 3.4). `handle` returns `nil` for "not mine" and `Data("{}".utf8)`
/// for success without a result.
public protocol LedgeService: Sendable {
    var name: String { get }
    func start(hub: Hub) async           // register slices, spawn tasks; must return promptly
    func stop() async
    func handle(action: String, params: Data) async throws -> Data?
}

public struct AssetData: Sendable {
    public var bytes: Data
    public var contentType: String
    public init(bytes: Data, contentType: String) {
        self.bytes = bytes
        self.contentType = contentType
    }
}

/// Fan-out of values to many `AsyncStream`s. Each subscriber buffers the newest `limit` values.
private struct Fanout<T: Sendable> {
    private var subscribers: [UUID: AsyncStream<T>.Continuation] = [:]

    mutating func add(limit: Int, onTermination: @escaping @Sendable (UUID) -> Void) -> AsyncStream<T> {
        let id = UUID()
        let (stream, cont) = AsyncStream<T>.makeStream(bufferingPolicy: .bufferingNewest(limit))
        cont.onTermination = { _ in onTermination(id) }
        subscribers[id] = cont
        return stream
    }
    mutating func remove(_ id: UUID) { subscribers[id] = nil }
    func yield(_ value: T) { for c in subscribers.values { c.yield(value) } }
}

public actor Hub {
    /// Per-subscriber buffer; the newest updates win when a client lags (clients re-fetch a snapshot on reconnect).
    static let bufferLimit = 256

    public nonisolated let paths: Paths
    public nonisolated let config: ConfigStore
    private let clock: LedgeClock
    private let logger: LedgeLogging

    private var store = SliceStore()
    private var sliceFanout = Fanout<SliceUpdate>()
    private var settingsFanout = Fanout<SettingsSlice>()
    private var currentSettings = SettingsSlice.defaults
    private var services: [LedgeService] = []
    private var assetProviders: [String: @Sendable (String) async -> AssetData?] = [:]
    private var clients = 0
    private var remotes = 0
    /// Open streams per paired device, so a reconnect that overlaps the old stream still counts one device.
    private var controlStreams: [String: Int] = [:]
    private var viewStreams: [String: Int] = [:]

    public init(paths: Paths, clock: LedgeClock = SystemClock(), logger: LedgeLogging = NullLogger()) {
        self.paths = paths
        self.config = ConfigStore(directory: paths.appSupport)
        self.clock = clock
        self.logger = logger
    }

    // MARK: slices

    public func publish<T: Codable & Sendable>(_ name: String, status: SliceStatus, message: String?, data: T?) {
        var raw: JSONValue?
        var status = status
        var message = message
        if let data {
            do {
                raw = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(data))
            } catch {
                logger.log(.error, "slice \(name): cannot encode data")
                status = .error
                message = "internal error"
            }
        }
        let env = store.put(name, status: status, message: message, updatedAt: Int(clock.now().timeIntervalSince1970), data: raw)
        sliceFanout.yield(SliceUpdate(name: name, envelope: env))
    }

    public func snapshot() -> [String: AnySliceEnvelope] { store.slices }

    public func subscribe() -> AsyncStream<SliceUpdate> {
        sliceFanout.add(limit: Self.bufferLimit) { [weak self] id in
            Task { await self?.removeSliceSubscriber(id) }
        }
    }
    private func removeSliceSubscriber(_ id: UUID) { sliceFanout.remove(id) }

    // MARK: clients

    /// Live SSE clients. The SSE route calls `clientConnected()` after subscribing and `clientDisconnected()` when the stream ends.
    public var connectedClients: Int { clients }
    /// The ones on a paired device. The Mac window's own stream stays open while the window is hidden, so it never counts.
    public var remoteClients: Int { remotes }
    public var connectedDevices: ConnectedDevices {
        ConnectedDevices(control: controlStreams.count,
                         view: viewStreams.keys.filter { controlStreams[$0] == nil }.count)
    }
    /// `remote` is a device with control access; `device` is its id, nil for the Mac window.
    public func clientConnected(remote: Bool = false, device: String? = nil) {
        clients += 1
        if remote { remotes += 1 }
        guard let device else { return }
        if remote { controlStreams[device, default: 0] += 1 } else { viewStreams[device, default: 0] += 1 }
    }
    public func clientDisconnected(remote: Bool = false, device: String? = nil) {
        clients = max(0, clients - 1)
        if remote { remotes = max(0, remotes - 1) }
        guard let device else { return }
        let open = (remote ? controlStreams[device] : viewStreams[device]) ?? 0
        let left: Int? = open > 1 ? open - 1 : nil
        if remote { controlStreams[device] = left } else { viewStreams[device] = left }
    }

    // MARK: settings

    public func settings() async -> SettingsSlice { currentSettings }

    public func settingsChanges() -> AsyncStream<SettingsSlice> {
        settingsFanout.add(limit: 16) { [weak self] id in
            Task { await self?.removeSettingsSubscriber(id) }
        }
    }
    private func removeSettingsSubscriber(_ id: UUID) { settingsFanout.remove(id) }

    /// Called ONLY by B7's SettingsService.
    public func updateSettings(_ s: SettingsSlice) async {
        currentSettings = s
        settingsFanout.yield(s)
    }

    // MARK: assets

    /// One provider per kind (`artwork`, `capture`, `icon`, `qr`); a later registration replaces the earlier one.
    public func registerAsset(kind: String, _ provider: @escaping @Sendable (_ id: String) async -> AssetData?) {
        assetProviders[kind] = provider
    }

    public func asset(kind: String, id: String) async -> AssetData? {
        guard let provider = assetProviders[kind] else { return nil }
        return await provider(id)
    }

    // MARK: actions

    public func setServices(_ services: [LedgeService]) { self.services = services }

    /// First non-nil service result wins; no service claims the action: `notFound`.
    public func perform(action: String, params: Data) async throws -> Data? {
        for service in services {
            if let result = try await service.handle(action: action, params: params) { return result }
        }
        throw LedgeError(code: .notFound, message: "unknown action")
    }
}

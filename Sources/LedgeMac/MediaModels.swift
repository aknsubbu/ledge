import Foundation
import LedgeCore
import LedgeProto

public enum MediaSource: Sendable, Equatable {
    case adapter
    case appleScript(bundleId: String)
}

public extension MediaCommand {
    static var repeatCycle: MediaCommand { .repeat }
}

public struct NowPlaying: Sendable, Equatable {
    public var source: MediaSource
    public var state: MediaState
    public var app: String?
    public var title: String?
    public var artist: String?
    public var album: String?
    public var elapsed: Double?
    public var duration: Double?
    public var shuffle: Bool?
    public var repeatMode: RepeatMode?
    public var artwork: Data?
    public var artworkMime: String?
    public var can: MediaCan?
    public var measuredAt: Date

    public init(
        source: MediaSource,
        state: MediaState,
        app: String? = nil,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        elapsed: Double? = nil,
        duration: Double? = nil,
        shuffle: Bool? = nil,
        repeatMode: RepeatMode? = nil,
        artwork: Data? = nil,
        artworkMime: String? = nil,
        can: MediaCan? = nil,
        measuredAt: Date = Date()
    ) {
        self.source = source
        self.state = state
        self.app = app
        self.title = title
        self.artist = artist
        self.album = album
        self.elapsed = elapsed
        self.duration = duration
        self.shuffle = shuffle
        self.repeatMode = repeatMode
        self.artwork = artwork
        self.artworkMime = artworkMime
        self.can = can
        self.measuredAt = measuredAt
    }
}

public protocol NowPlayingProviding: Sendable {
    var isAvailable: Bool { get }
    var updates: AsyncStream<NowPlaying?> { get }
    var denialMessage: String? { get async }
    func start() async
    func stop() async
    func send(_ c: MediaCommand, current: NowPlaying?) async throws
    /// `true` while a better provider has a song, so this one can stop polling.
    func setStandby(_ standby: Bool) async
}

public extension NowPlayingProviding {
    var denialMessage: String? { get async { nil } }
    func setStandby(_ standby: Bool) async {}
    func start() async {}
    func stop() async {}
}

/// Streams stdout lines from a long-lived child process; ends on exit and terminates the child on cancel.
public protocol LineStreaming: Sendable {
    func start(_ exe: String, _ args: [String]) -> AsyncThrowingStream<Data, Error>
}

/// Runs an AppleScript source string in-process; error `-1743` maps to `LedgeError(code: .denied, ...)`.
public protocol AppleScriptRunning: Sendable {
    func run(_ source: String) throws -> String
}

/// Checks whether a given bundle identifier currently has a running process.
public protocol RunningAppChecking: Sendable {
    func isRunning(_ bundleId: String) -> Bool
}

/// Exponential backoff schedule: 1, 2, 4, 8, 16, 30, 30, ...
public struct Backoff: Sendable {
    private var attempt: Int = 0

    public init() {}

    public mutating func next() -> TimeInterval {
        let delay: TimeInterval
        switch attempt {
        case 0: delay = 1
        case 1: delay = 2
        case 2: delay = 4
        case 3: delay = 8
        case 4: delay = 16
        default: delay = 30
        }
        if attempt < 5 { attempt += 1 }
        return delay
    }

    public mutating func reset() {
        attempt = 0
    }
}

public enum MediaFeatureFlags {
    public static let adapterEnabled = true
}

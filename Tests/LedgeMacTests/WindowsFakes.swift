import Foundation
import CoreGraphics
import LedgeCore
import LedgeProto
@testable import LedgeMac

/// In-memory CGWindowList double. Never touches real windows.
final class WindowListingFake: WindowListing, @unchecked Sendable {
    private let lock = NSLock()
    private var _windows: [NativeWindowInfo] = []
    private var _listCalls = 0

    var windowsList: [NativeWindowInfo] {
        get { lock.withLock { _windows } }
        set { lock.withLock { _windows = newValue } }
    }
    var listCalls: Int { lock.withLock { _listCalls } }

    func windows() -> [NativeWindowInfo] {
        lock.withLock {
            _listCalls += 1
            return _windows
        }
    }
}

/// In-memory NSScreen double.
final class ScreenProviderFake: ScreenProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _screens: [ScreenInfo]
    private var _primaryHeight: CGFloat

    init(screens: [ScreenInfo] = [WindowsTestFixtures.mainScreen], primaryHeight: CGFloat = 982) {
        _screens = screens
        _primaryHeight = primaryHeight
    }

    var screensList: [ScreenInfo] {
        get { lock.withLock { _screens } }
        set { lock.withLock { _screens = newValue } }
    }
    var primaryHeightValue: CGFloat {
        get { lock.withLock { _primaryHeight } }
        set { lock.withLock { _primaryHeight = newValue } }
    }

    func screens() -> [ScreenInfo] { lock.withLock { _screens } }
    var primaryHeight: CGFloat { lock.withLock { _primaryHeight } }
}

/// In-memory AXUIElement double. Never calls Accessibility APIs or moves real windows.
final class WindowAccessorFake: WindowAccessing, @unchecked Sendable {
    private let lock = NSLock()
    private var _trusted = true
    private var _titles: [Int: String?] = [:]
    private var _fullscreen: [Int: Bool] = [:]
    private var _setFrames: [(id: Int, rect: CGRect)] = []
    private var _titleCalls = 0
    private var _setError: Error?

    var isTrustedValue: Bool {
        get { lock.withLock { _trusted } }
        set { lock.withLock { _trusted = newValue } }
    }
    var titles: [Int: String?] {
        get { lock.withLock { _titles } }
        set { lock.withLock { _titles = newValue } }
    }
    var fullscreen: [Int: Bool] {
        get { lock.withLock { _fullscreen } }
        set { lock.withLock { _fullscreen = newValue } }
    }
    var setFrames: [(id: Int, rect: CGRect)] { lock.withLock { _setFrames } }
    var titleCalls: Int { lock.withLock { _titleCalls } }
    var setError: Error? {
        get { lock.withLock { _setError } }
        set { lock.withLock { _setError = newValue } }
    }

    var isTrusted: Bool { isTrustedValue }

    func title(of w: NativeWindowInfo) -> String? {
        lock.withLock {
            _titleCalls += 1
            return _titles[w.id] ?? nil
        }
    }

    func isFullscreen(_ w: NativeWindowInfo) -> Bool? {
        lock.withLock { _fullscreen[w.id] ?? false }
    }

    func setFrame(_ r: CGRect, of w: NativeWindowInfo) throws {
        try lock.withLock {
            if let err = _setError { throw err }
            _setFrames.append((w.id, r))
        }
    }
}

final class WindowsSettingsFake: WindowsSettingsReading, @unchecked Sendable {
    private let lock = NSLock()
    private var _target: String?
    var target: String? {
        get { lock.withLock { _target } }
        set { lock.withLock { _target = newValue } }
    }
    func windowsTarget() async -> String? { target }
}

final class ClientCounterFake: @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    var count: Int {
        get { lock.withLock { _count } }
        set { lock.withLock { _count = newValue } }
    }
}

enum WindowsTestFixtures {
    static let primaryHeight: CGFloat = 982

    static let mainScreen = ScreenInfo(
        id: 1,
        name: "main",
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
        isMain: true
    )

    static let leftScreen = ScreenInfo(
        id: 2,
        name: "left",
        frame: CGRect(x: -2560, y: 0, width: 2560, height: 1440),
        visibleFrame: CGRect(x: -2560, y: 0, width: 2560, height: 1415),
        isMain: false
    )

    static let aboveScreen = ScreenInfo(
        id: 3,
        name: "above",
        frame: CGRect(x: 0, y: 982, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 0, y: 982, width: 1920, height: 1055),
        isMain: false
    )

    static func window(
        id: Int,
        pid: Int32 = 100,
        app: String = "Terminal",
        bundleId: String? = "com.apple.Terminal",
        frame: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600),
        layer: Int = 0,
        onScreen: Bool = true,
        frontmost: Bool = false
    ) -> NativeWindowInfo {
        NativeWindowInfo(
            id: id,
            pid: pid,
            app: app,
            bundleId: bundleId,
            frame: frame,
            layer: layer,
            onScreen: onScreen,
            frontmost: frontmost
        )
    }
}

struct WindowsHarness {
    let service: WindowsService
    let windows: WindowListingFake
    let screens: ScreenProviderFake
    let ax: WindowAccessorFake
    let settings: WindowsSettingsFake
    let clients: ClientCounterFake
    let clock: ManualClock
    let hub: Hub
    let activate: AsyncStream<Void>.Continuation
    let ledgePid: Int32 = 9999

    init(trusted: Bool = true, screens screensList: [ScreenInfo] = [WindowsTestFixtures.mainScreen]) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-win-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        hub = Hub(paths: Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot")))
        windows = WindowListingFake()
        screens = ScreenProviderFake(screens: screensList, primaryHeight: WindowsTestFixtures.primaryHeight)
        ax = WindowAccessorFake()
        ax.isTrustedValue = trusted
        settings = WindowsSettingsFake()
        clients = ClientCounterFake()
        clock = ManualClock()
        let (stream, cont) = AsyncStream<Void>.makeStream()
        activate = cont
        let clientsBox = clients
        service = WindowsService(
            windows: windows,
            screens: screens,
            ax: ax,
            settings: settings,
            ledgePid: ledgePid,
            clientCount: { clientsBox.count },
            clock: clock,
            activations: stream
        )
    }

    func start() async {
        await hub.setServices([service])
        await service.start(hub: hub)
    }

    func slice(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status != .loading }) async -> AnySliceEnvelope? {
        await macWaitSlice(hub, "windows", predicate)
    }

    func windowsSlice(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status == .ok }) async -> WindowsSlice? {
        await slice(predicate)?.decoded(WindowsSlice.self)
    }

    func waitForSleepers(_ n: Int = 1) async {
        let deadline = Date().addingTimeInterval(3)
        while clock.sleeperCount < n && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    func call(_ action: String, _ json: String) async throws -> Data? {
        try await service.handle(action: action, params: Data(json.utf8))
    }
}

// MARK: - AppLauncher fakes

final class AppResolverFake: AppResolving, @unchecked Sendable {
    private let lock = NSLock()
    private var _urls: [String: URL] = [:]
    private var _calls: [String] = []

    var urls: [String: URL] {
        get { lock.withLock { _urls } }
        set { lock.withLock { _urls = newValue } }
    }
    var calls: [String] { lock.withLock { _calls } }

    func appURL(bundleId: String) -> URL? {
        lock.withLock {
            _calls.append(bundleId)
            return _urls[bundleId]
        }
    }
}

final class AppOpenerFake: AppOpening, @unchecked Sendable {
    private let lock = NSLock()
    private var _opened: [URL] = []
    private var _error: Error?

    var opened: [URL] { lock.withLock { _opened } }
    var error: Error? {
        get { lock.withLock { _error } }
        set { lock.withLock { _error = newValue } }
    }

    func open(_ url: URL) async throws {
        try lock.withLock {
            if let err = _error { throw err }
            _opened.append(url)
        }
    }
}

final class IconRendererFake: IconRendering, @unchecked Sendable {
    private let lock = NSLock()
    private var _renders: [(url: URL, pixels: Int)] = []
    private var _dataByURL: [URL: Data] = [:]
    var defaultData: Data? = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    var renders: [(url: URL, pixels: Int)] { lock.withLock { _renders } }
    var dataByURL: [URL: Data] {
        get { lock.withLock { _dataByURL } }
        set { lock.withLock { _dataByURL = newValue } }
    }

    func pngData(forAppAt url: URL, pixels: Int) -> Data? {
        lock.withLock {
            _renders.append((url, pixels))
            return _dataByURL[url] ?? defaultData
        }
    }
}

struct AppLauncherHarness {
    let service: AppLauncherService
    let resolver: AppResolverFake
    let opener: AppOpenerFake
    let renderer: IconRendererFake
    let hub: Hub

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-launcher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        hub = Hub(paths: Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot")))
        resolver = AppResolverFake()
        opener = AppOpenerFake()
        renderer = IconRendererFake()
        service = AppLauncherService(resolver: resolver, opener: opener, renderer: renderer)
    }

    func start() async {
        await hub.setServices([service])
        await service.start(hub: hub)
    }

    func call(_ action: String, _ json: String) async throws -> Data? {
        try await service.handle(action: action, params: Data(json.utf8))
    }
}

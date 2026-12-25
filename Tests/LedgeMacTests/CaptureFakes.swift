import CoreGraphics
import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeMac

// MARK: - Capture fakes

final class CaptureGrabberFake: ScreenGrabbing, @unchecked Sendable {
    private let lock = NSLock()
    private var _preflight = true
    private var _inventory = CaptureDisplayInventory(
        screens: [ScreenInfo(id: 1, name: "Main", frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950), isMain: true)]
    )
    private var _pngData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    private var _error: Error?
    private var _capturedCalls: [(display: ScreenInfo?, excludingOwnWindows: Bool)] = []

    var preflightResult: Bool {
        get { lock.withLock { _preflight } }
        set { lock.withLock { _preflight = newValue } }
    }
    var inventory: CaptureDisplayInventory {
        get { lock.withLock { _inventory } }
        set { lock.withLock { _inventory = newValue } }
    }
    var pngData: Data {
        get { lock.withLock { _pngData } }
        set { lock.withLock { _pngData = newValue } }
    }
    var error: Error? {
        get { lock.withLock { _error } }
        set { lock.withLock { _error = newValue } }
    }
    var capturedCalls: [(display: ScreenInfo?, excludingOwnWindows: Bool)] {
        lock.withLock { _capturedCalls }
    }

    private var _accessRequests = 0
    var accessRequests: Int { lock.withLock { _accessRequests } }

    func preflight() -> Bool { lock.withLock { _preflight } }
    func requestAccess() { lock.withLock { _accessRequests += 1 } }
    func displays() -> CaptureDisplayInventory { lock.withLock { _inventory } }
    func capturePNG(display: ScreenInfo?, excludingOwnWindows: Bool) async throws -> Data {
        let err = lock.withLock { () -> Error? in
            _capturedCalls.append((display, excludingOwnWindows))
            return _error
        }
        if let err { throw err }
        return lock.withLock { _pngData }
    }
}

final class CaptureTextRecognizerFake: TextRecognizing, @unchecked Sendable {
    private let lock = NSLock()
    private var _result: Result<String, Error> = .success("Hello world")
    private var _calls: [Data] = []

    var result: Result<String, Error> {
        get { lock.withLock { _result } }
        set { lock.withLock { _result = newValue } }
    }
    var calls: [Data] { lock.withLock { _calls } }

    func recognize(png: Data) async throws -> String {
        let res = lock.withLock { () -> Result<String, Error> in
            _calls.append(png)
            return _result
        }
        return try res.get()
    }
}

final class CaptureSettingsFake: CaptureSettingsReading, @unchecked Sendable {
    private let lock = NSLock()
    private var _target: String?
    init(target: String? = nil) { _target = target }
    var target: String? {
        get { lock.withLock { _target } }
        set { lock.withLock { _target = newValue } }
    }
    func captureTarget() async -> String? { lock.withLock { _target } }
}

// MARK: - Clipboard fake

final class ClipboardPasteboardFake: PasteboardReading, PasteboardWriting, @unchecked Sendable {
    private let lock = NSLock()
    private var _snapshot: PasteboardSnapshot
    private var _access: PasteboardAccess = .allowed
    private var _snapshotReadCount = 0
    private var _changeCountReadCount = 0
    private var _writes: [String] = []
    private var _imageWrites: [Data] = []
    private var _refusesImages = false

    init(changeCount: Int = 0, types: [String] = [], text: String? = nil) {
        _snapshot = PasteboardSnapshot(changeCount: changeCount, types: types, text: text)
    }

    var changeCount: Int {
        lock.withLock {
            _changeCountReadCount += 1
            return _snapshot.changeCount
        }
    }

    var accessState: PasteboardAccess {
        get { lock.withLock { _access } }
        set { lock.withLock { _access = newValue } }
    }

    var snapshotReadCount: Int { lock.withLock { _snapshotReadCount } }
    var changeCountReadCount: Int { lock.withLock { _changeCountReadCount } }
    var writes: [String] { lock.withLock { _writes } }
    var imageWrites: [Data] { lock.withLock { _imageWrites } }
    var refusesImages: Bool {
        get { lock.withLock { _refusesImages } }
        set { lock.withLock { _refusesImages = newValue } }
    }

    func write(png: Data) -> Int? {
        lock.withLock {
            if _refusesImages { return nil }
            _imageWrites.append(png)
            let next = _snapshot.changeCount + 1
            _snapshot = PasteboardSnapshot(changeCount: next, types: ["public.png"], text: nil)
            return next
        }
    }

    func setContent(types: [String] = ["public.utf8-plain-text"], text: String?) {
        lock.withLock {
            let next = _snapshot.changeCount + 1
            _snapshot = PasteboardSnapshot(changeCount: next, types: types, text: text)
        }
    }

    func snapshot() -> PasteboardSnapshot {
        lock.withLock {
            _snapshotReadCount += 1
            return _snapshot
        }
    }

    func access() -> PasteboardAccess {
        lock.withLock { _access }
    }

    @discardableResult
    func write(_ text: String) -> Int {
        lock.withLock {
            _writes.append(text)
            let next = _snapshot.changeCount + 1
            _snapshot = PasteboardSnapshot(changeCount: next, types: ["public.utf8-plain-text"], text: text)
            return next
        }
    }
}

// MARK: - Camera fake

final class CameraMonitorFake: CameraMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _deviceIDs: [UInt32]
    private var _running: Set<UInt32>
    private var _deviceQueryCount = 0
    private let continuation: AsyncStream<Void>.Continuation
    let changes: AsyncStream<Void>

    init(deviceIDs: [UInt32] = [101], running: Set<UInt32> = []) {
        _deviceIDs = deviceIDs
        _running = running
        (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(8))
    }

    var devices: [UInt32] {
        get { lock.withLock { _deviceIDs } }
        set { lock.withLock { _deviceIDs = newValue } }
    }

    var runningDevices: Set<UInt32> {
        get { lock.withLock { _running } }
        set { lock.withLock { _running = newValue } }
    }

    var deviceQueryCount: Int { lock.withLock { _deviceQueryCount } }

    func emitChange() { continuation.yield() }

    func deviceIDs() -> [UInt32] {
        lock.withLock {
            _deviceQueryCount += 1
            return _deviceIDs
        }
    }

    func isRunningSomewhere(_ id: UInt32) -> Bool {
        lock.withLock { _running.contains(id) }
    }
}

// MARK: - Harnesses & helpers

struct CaptureHarness {
    let service: CaptureService
    let grabber: CaptureGrabberFake
    let recognizer: CaptureTextRecognizerFake
    let runner: FakeCommandRunner
    let pasteboard: ClipboardPasteboardFake
    let settings: CaptureSettingsFake
    let clock: ManualClock
    let hub: Hub
    let rootDir: URL
    let capturesDir: URL
    let tempDir: URL

    init(
        now: Date = Date(timeIntervalSince1970: 1_795_688_100), // overridden in tests
        runnerHandler: @escaping FakeCommandRunner.Handler = { _, _ in CommandResult(status: 0) }
    ) throws {
        rootDir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-capture-\(UUID().uuidString)", isDirectory: true)
        capturesDir = rootDir.appendingPathComponent("dot/captures", isDirectory: true)
        tempDir = rootDir.appendingPathComponent("tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: capturesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        hub = Hub(paths: Paths(appSupport: rootDir, dotLedge: rootDir.appendingPathComponent("dot", isDirectory: true)))
        clock = ManualClock(start: now)
        grabber = CaptureGrabberFake()
        recognizer = CaptureTextRecognizerFake()
        runner = FakeCommandRunner(runnerHandler)
        pasteboard = ClipboardPasteboardFake()
        settings = CaptureSettingsFake()
        service = CaptureService(
            grabber: grabber,
            recognizer: recognizer,
            runner: runner,
            pasteboard: pasteboard,
            settings: settings,
            clock: clock,
            capturesDir: capturesDir,
            tempDir: tempDir
        )
    }

    func start() async {
        await hub.setServices([service])
        await service.start(hub: hub)
    }

    func call(_ action: String, _ json: String = "{}") async throws -> Data? {
        try await service.handle(action: action, params: Data(json.utf8))
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: rootDir)
    }
}

struct ClipboardHarness {
    let service: ClipboardService
    let pasteboard: ClipboardPasteboardFake
    let clock: ManualClock
    let hub: Hub
    let rootDir: URL
    let activationCont: AsyncStream<Void>.Continuation

    init(initialChangeCount: Int = 5, initialText: String? = "existing", now: Date = Date(timeIntervalSince1970: 1_700_000_000)) throws {
        rootDir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-clipboard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        hub = Hub(paths: Paths(appSupport: rootDir, dotLedge: rootDir.appendingPathComponent("dot", isDirectory: true)))
        clock = ManualClock(start: now)
        pasteboard = ClipboardPasteboardFake(changeCount: initialChangeCount, types: ["public.utf8-plain-text"], text: initialText)
        let (activations, cont) = AsyncStream<Void>.makeStream()
        activationCont = cont
        service = ClipboardService(pasteboard: pasteboard, clock: clock, activations: activations)
    }

    func start() async {
        await hub.setServices([service])
        await service.start(hub: hub)
    }

    func slice(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status != .loading }) async -> AnySliceEnvelope? {
        await captureWaitSlice(hub, "clipboard", predicate)
    }

    func clipboard(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status == .ok }) async -> ClipboardSlice? {
        await slice(predicate)?.decoded(ClipboardSlice.self)
    }

    func call(_ action: String, _ json: String) async throws -> Data? {
        try await service.handle(action: action, params: Data(json.utf8))
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: rootDir)
    }
}

struct CameraHarness {
    let service: CameraService
    let monitor: CameraMonitorFake
    let hub: Hub
    let rootDir: URL

    init(deviceIDs: [UInt32] = [101], running: Set<UInt32> = []) throws {
        rootDir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-camera-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        hub = Hub(paths: Paths(appSupport: rootDir, dotLedge: rootDir.appendingPathComponent("dot", isDirectory: true)))
        monitor = CameraMonitorFake(deviceIDs: deviceIDs, running: running)
        service = CameraService(monitor: monitor)
    }

    func start() async {
        await hub.setServices([service])
        await service.start(hub: hub)
    }

    func slice(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status != .loading }) async -> AnySliceEnvelope? {
        await captureWaitSlice(hub, "camera", predicate)
    }

    func camera(_ predicate: @Sendable (AnySliceEnvelope) -> Bool = { $0.status == .ok }) async -> CameraSlice? {
        await slice(predicate)?.decoded(CameraSlice.self)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: rootDir)
    }
}

func captureWaitSlice(_ hub: Hub, _ name: String, _ predicate: @Sendable (AnySliceEnvelope) -> Bool = { _ in true }) async -> AnySliceEnvelope? {
    let deadline = Date().addingTimeInterval(3)
    while Date() < deadline {
        if let env = await hub.snapshot()[name], predicate(env) { return env }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await hub.snapshot()[name]
}

@discardableResult
func captureDrive(_ clock: ManualClock, step: Duration = .milliseconds(500), until condition: @Sendable () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        if clock.sleeperCount > 0 { clock.advance(by: step) } else { try? await Task.sleep(for: .milliseconds(5)) }
    }
    return condition()
}

@discardableResult
func captureThrownError(_ body: () async throws -> Data?) async -> LedgeError? {
    do { _ = try await body(); return nil } catch let e as LedgeError { return e } catch { return nil }
}

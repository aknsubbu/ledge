import Foundation
import LedgeCore
import LedgeProto

/// Handles `capture.screen` (ScreenCaptureKit PNG into `Paths.captures`, pruned to newest 20)
/// and `capture.ocr` (interactive region selection + Vision OCR + pasteboard copy).
public final class CaptureService: LedgeService {
    static let deniedMessage = "Screen Recording access denied — enable Ledge in System Settings › Privacy & Security › Screen & System Audio Recording, then reopen Ledge"

    public let name = "capture"
    private let engine: CaptureEngine
    private let hubBridge: CaptureHubBridge?

    public convenience init() {
        let bridge = CaptureHubBridge()
        self.init(
            grabber: ScreenCaptureKitGrabber(),
            recognizer: VisionTextRecognizer(),
            runner: ProcessCommandRunner(),
            pasteboard: SystemPasteboardAdapter(),
            settings: bridge,
            clock: SystemClock(),
            explicitCapturesDir: nil,
            tempDir: FileManager.default.temporaryDirectory,
            hubBridge: bridge
        )
    }

    public init(
        grabber: ScreenGrabbing,
        recognizer: TextRecognizing,
        runner: CommandRunning,
        pasteboard: PasteboardWriting,
        settings: CaptureSettingsReading,
        clock: LedgeClock,
        capturesDir: URL,
        tempDir: URL
    ) {
        self.hubBridge = nil
        self.engine = CaptureEngine(
            grabber: grabber,
            recognizer: recognizer,
            runner: runner,
            pasteboard: pasteboard,
            settings: settings,
            clock: clock,
            explicitCapturesDir: capturesDir,
            tempDir: tempDir
        )
    }

    init(
        grabber: ScreenGrabbing,
        recognizer: TextRecognizing,
        runner: CommandRunning,
        pasteboard: PasteboardWriting,
        settings: CaptureSettingsReading,
        clock: LedgeClock,
        explicitCapturesDir: URL?,
        tempDir: URL,
        hubBridge: CaptureHubBridge? = nil
    ) {
        self.hubBridge = hubBridge
        self.engine = CaptureEngine(
            grabber: grabber,
            recognizer: recognizer,
            runner: runner,
            pasteboard: pasteboard,
            settings: settings,
            clock: clock,
            explicitCapturesDir: explicitCapturesDir,
            tempDir: tempDir
        )
    }

    public func start(hub: Hub) async {
        hubBridge?.attach(hub)
        await engine.start(hub: hub)
    }

    public func stop() async {
        await engine.stop()
    }

    public func handle(action: String, params: Data) async throws -> Data? {
        try await engine.handle(action: action, params: params)
    }
}

final class CaptureHubBridge: CaptureSettingsReading, @unchecked Sendable {
    private let lock = NSLock()
    private weak var hub: Hub?

    func attach(_ hub: Hub) { lock.withLock { self.hub = hub } }

    func captureTarget() async -> String? {
        let hub = lock.withLock { self.hub }
        return await hub?.settings().display.windowsTarget
    }
}

private actor CaptureEngine {
    private static let maxKeptCaptures = 20
    private static let screencaptureExe = "/usr/sbin/screencapture"
    private static let ocrTimeout: TimeInterval = 120
    private static let filenameRegex = try! NSRegularExpression(pattern: #"\A(\d{8}-\d{6})(?:_(\d+))?\.png\z"#)

    private let grabber: ScreenGrabbing
    private let recognizer: TextRecognizing
    private let runner: CommandRunning
    private let pasteboard: PasteboardWriting
    private let settings: CaptureSettingsReading
    private let clock: LedgeClock
    private let explicitCapturesDir: URL?
    private let tempDir: URL

    private var resolvedCapturesDir: URL?

    init(
        grabber: ScreenGrabbing,
        recognizer: TextRecognizing,
        runner: CommandRunning,
        pasteboard: PasteboardWriting,
        settings: CaptureSettingsReading,
        clock: LedgeClock,
        explicitCapturesDir: URL?,
        tempDir: URL
    ) {
        self.grabber = grabber
        self.recognizer = recognizer
        self.runner = runner
        self.pasteboard = pasteboard
        self.settings = settings
        self.clock = clock
        self.explicitCapturesDir = explicitCapturesDir
        self.resolvedCapturesDir = explicitCapturesDir
        self.tempDir = tempDir
    }

    func start(hub: Hub) async {
        resolvedCapturesDir = explicitCapturesDir ?? hub.paths.captures
        await hub.registerAsset(kind: "capture") { [weak self] id in
            await self?.serveAsset(id: id)
        }
    }

    func stop() {}

    func handle(action: String, params: Data) async throws -> Data? {
        switch action {
        case "capture.screen":
            try validateEmptyParams(params, as: CaptureScreenParams.self)
            return try await captureScreen()
        case "capture.ocr":
            try validateEmptyParams(params, as: CaptureOcrParams.self)
            return try await captureOCR()
        default:
            return nil
        }
    }

    private func captureScreen() async throws -> Data {
        guard grabber.preflight() else {
            grabber.requestAccess()
            throw LedgeError(code: .denied, message: CaptureService.deniedMessage)
        }
        guard let capturesDir = resolvedCapturesDir else {
            throw LedgeError(code: .internal, message: "Capture directory not configured")
        }

        let targetName = await settings.captureTarget()
        let inv = grabber.displays()
        let chosen: ScreenInfo?
        if let targetName, inv.screens.contains(where: { $0.name == targetName }) {
            chosen = DisplayChooser.pick(target: targetName, screens: inv.screens)
        } else {
            let nonLedge = inv.screens.filter { !inv.ledgeScreenIDs.contains($0.id) }
            chosen = DisplayChooser.pick(target: nil, screens: nonLedge)
                ?? DisplayChooser.pick(target: nil, screens: inv.screens)
        }

        let png: Data
        do {
            png = try await grabber.capturePNG(display: chosen, excludingOwnWindows: true)
        } catch let e as LedgeError {
            throw e
        } catch {
            throw LedgeError(code: .internal, message: "Screen capture failed")
        }

        do {
            try FileManager.default.createDirectory(at: capturesDir, withIntermediateDirectories: true)
            // Screenshots show whatever was on screen: owner only, tightening a directory made by an older build.
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: capturesDir.path)
        } catch {
            throw LedgeError(code: .internal, message: "Could not create captures directory")
        }

        let stamp = formatTimestamp(clock.now())
        let filename = nextAvailableFilename(stamp: stamp, in: capturesDir)
        let fileURL = capturesDir.appendingPathComponent(filename)

        do {
            try png.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            throw LedgeError(code: .internal, message: "Could not save capture")
        }

        pruneCaptures(in: capturesDir)

        let result = CaptureScreenResult(path: fileURL.path, url: "/api/assets/capture/\(filename)")
        return try JSONEncoder().encode(result)
    }

    private func captureOCR() async throws -> Data {
        guard grabber.preflight() else {
            grabber.requestAccess()
            throw LedgeError(code: .denied, message: CaptureService.deniedMessage)
        }

        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let tempURL = tempDir.appendingPathComponent("ledge-ocr-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let cmdResult: CommandResult
        do {
            cmdResult = try await runner.run(Self.screencaptureExe, ["-i", "-x", tempURL.path], timeout: Self.ocrTimeout)
        } catch CommandError.timedOut {
            throw LedgeError(code: .unavailable, message: "Selection cancelled")
        } catch {
            throw LedgeError(code: .internal, message: "Screen capture failed")
        }

        guard cmdResult.status == 0,
              FileManager.default.fileExists(atPath: tempURL.path),
              let pngData = try? Data(contentsOf: tempURL),
              !pngData.isEmpty else {
            throw LedgeError(code: .unavailable, message: "Selection cancelled")
        }

        let recognized: String
        do {
            recognized = try await recognizer.recognize(png: pngData)
        } catch let e as LedgeError {
            throw e
        } catch {
            throw LedgeError(code: .internal, message: "Text recognition failed")
        }

        let trimmed = recognized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LedgeError(code: .unavailable, message: "No text found")
        }

        pasteboard.write(trimmed)
        return try JSONEncoder().encode(CaptureOcrResult(text: trimmed))
    }

    private func serveAsset(id: String) -> AssetData? {
        guard Self.parseCaptureFilename(id) != nil,
              let capturesDir = resolvedCapturesDir else {
            return nil
        }
        let url = capturesDir.appendingPathComponent(id)
        guard let bytes = try? Data(contentsOf: url) else {
            return nil
        }
        return AssetData(bytes: bytes, contentType: "image/png")
    }

    private func formatTimestamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }

    private func nextAvailableFilename(stamp: String, in dir: URL) -> String {
        let base = "\(stamp).png"
        if !FileManager.default.fileExists(atPath: dir.appendingPathComponent(base).path) {
            return base
        }
        var n = 2
        while true {
            let candidate = "\(stamp)_\(n).png"
            if !FileManager.default.fileExists(atPath: dir.appendingPathComponent(candidate).path) {
                return candidate
            }
            n += 1
        }
    }

    private func pruneCaptures(in dir: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        let matching = names.compactMap { name -> (name: String, stamp: String, suffix: Int)? in
            guard let parsed = Self.parseCaptureFilename(name) else { return nil }
            return (name, parsed.stamp, parsed.suffix)
        }
        guard matching.count > Self.maxKeptCaptures else { return }
        let sortedDesc = matching.sorted { a, b in
            if a.stamp != b.stamp { return a.stamp > b.stamp }
            return a.suffix > b.suffix
        }
        for stale in sortedDesc.dropFirst(Self.maxKeptCaptures) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(stale.name))
        }
    }

    private static func parseCaptureFilename(_ name: String) -> (stamp: String, suffix: Int)? {
        let range = NSRange(name.startIndex..<name.endIndex, in: name)
        guard let match = filenameRegex.firstMatch(in: name, range: range),
              let stampRange = Range(match.range(at: 1), in: name) else {
            return nil
        }
        let stamp = String(name[stampRange])
        let suffix: Int
        if match.range(at: 2).location != NSNotFound,
           let sufRange = Range(match.range(at: 2), in: name),
           let parsed = Int(name[sufRange]) {
            suffix = parsed
        } else {
            suffix = 1
        }
        return (stamp, suffix)
    }

    private func validateEmptyParams<T: Decodable>(_ params: Data, as type: T.Type) throws {
        guard !params.isEmpty else { return }
        do {
            _ = try JSONDecoder().decode(T.self, from: params)
        } catch {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }
    }
}

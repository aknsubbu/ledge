import AppKit
import Foundation
import LedgeCore
import LedgeProto

/// Memory-only clipboard history (max 20 items, skips `ConcealedType` / `TransientType`).
/// Polls `NSPasteboard.changeCount` every 0.5 s and handles `clipboard.copy` and `clipboard.copyImage`.
public final class ClipboardService: LedgeService {
    static let deniedMessage = "Paste from Other Apps access denied — enable Ledge in System Settings › Privacy & Security › Paste from Other Apps"

    public let name = "clipboard"
    private let engine: ClipboardEngine

    public convenience init() {
        self.init(
            pasteboard: SystemPasteboardAdapter(),
            clock: SystemClock(),
            activations: Self.appActivations()
        )
    }

    public init(
        pasteboard: PasteboardReading & PasteboardWriting,
        clock: LedgeClock,
        activations: AsyncStream<Void> = AsyncStream { $0.finish() }
    ) {
        self.engine = ClipboardEngine(pasteboard: pasteboard, clock: clock, activations: activations)
    }

    public func start(hub: Hub) async { await engine.start(hub: hub) }
    public func stop() async { await engine.stop() }
    public func handle(action: String, params: Data) async throws -> Data? { try await engine.handle(action: action, params: params) }

    private static func appActivations() -> AsyncStream<Void> {
        AsyncStream { cont in
            let token = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: nil
            ) { _ in cont.yield() }
            cont.onTermination = { _ in NotificationCenter.default.removeObserver(token) }
        }
    }
}

private actor ClipboardEngine {
    private struct Entry: Sendable {
        let id: String
        let preview: String
        let at: Int
        let fullText: String
    }

    private static let pollInterval: Duration = .milliseconds(500)
    private static let maxItems = 20
    private static let maxPreviewLength = 120
    private static let concealedType = "org.nspasteboard.ConcealedType"
    private static let transientType = "org.nspasteboard.TransientType"

    private let pasteboard: PasteboardReading & PasteboardWriting
    private let clock: LedgeClock
    private let activations: AsyncStream<Void>

    private var hub: Hub?
    private var tasks: [Task<Void, Never>] = []
    private var running = false
    private var lastChangeCount: Int?
    private var ownChangeCounts = Set<Int>()
    private var entries: [Entry] = []
    private var nextId = 1
    private var lastPublishedDenied = false

    init(
        pasteboard: PasteboardReading & PasteboardWriting,
        clock: LedgeClock,
        activations: AsyncStream<Void>
    ) {
        self.pasteboard = pasteboard
        self.clock = clock
        self.activations = activations
    }

    func start(hub: Hub) async {
        guard !running else { return }
        running = true
        self.hub = hub
        lastPublishedDenied = false
        await hub.publish("clipboard", status: .loading, message: nil, data: Optional<ClipboardSlice>.none)

        // Baseline at start without ingesting pre-existing pasteboard contents.
        lastChangeCount = pasteboard.changeCount
        if pasteboard.access() == .denied {
            lastPublishedDenied = true
            await hub.publish("clipboard", status: .denied, message: ClipboardService.deniedMessage, data: Optional<ClipboardSlice>.none)
        } else {
            await publishCurrentSlice()
        }

        let clock = self.clock
        let activations = self.activations
        tasks = [
            Task { [weak self] in
                while !Task.isCancelled {
                    do { try await clock.sleep(for: Self.pollInterval) } catch { return }
                    await self?.pollOnce()
                }
            },
            Task { [weak self] in
                for await _ in activations {
                    await self?.pollOnce()
                }
            },
        ]
    }

    func stop() {
        running = false
        for t in tasks { t.cancel() }
        tasks = []
        entries = []
        ownChangeCounts = []
        lastChangeCount = nil
        lastPublishedDenied = false
    }

    func handle(action: String, params: Data) async throws -> Data? {
        if action == "clipboard.copyImage" { return try copyImage(params) }
        guard action == "clipboard.copy" else { return nil }
        let p: ClipboardCopyParams
        do {
            p = try JSONDecoder().decode(ClipboardCopyParams.self, from: params)
        } catch {
            throw LedgeError(code: .badRequest, message: "invalid parameters")
        }

        guard let index = entries.firstIndex(where: { $0.id == p.id }) else {
            throw LedgeError(code: .notFound, message: "Clipboard item not found")
        }

        let entry = entries.remove(at: index)
        entries.insert(entry, at: 0)
        let writtenCount = pasteboard.write(entry.fullText)
        ownChangeCounts.insert(writtenCount)
        await publishCurrentSlice()
        return Data("{}".utf8)
    }

    // Pictures are not kept in the history, which lists text only.
    private func copyImage(_ params: Data) throws -> Data {
        guard let request = try? JSONDecoder().decode(ClipboardCopyImageParams.self, from: params) else {
            throw LedgeError(code: .badRequest, message: "expected a base64 PNG")
        }
        let png = try CanvasPNG.decode(request.pngBase64)
        guard let writtenCount = pasteboard.write(png: png) else {
            throw LedgeError(code: .internal, message: "could not copy to the clipboard")
        }
        ownChangeCounts.insert(writtenCount)
        return Data("{}".utf8)
    }

    private func pollOnce() async {
        guard running, let hub else { return }
        if pasteboard.access() == .denied {
            if !lastPublishedDenied {
                lastPublishedDenied = true
                await hub.publish("clipboard", status: .denied, message: ClipboardService.deniedMessage, data: Optional<ClipboardSlice>.none)
            }
            return
        }

        var needsPublish = false
        if lastPublishedDenied {
            lastPublishedDenied = false
            needsPublish = true
        }

        let currentCount = pasteboard.changeCount
        if currentCount != lastChangeCount {
            lastChangeCount = currentCount
            if ownChangeCounts.remove(currentCount) != nil {
                if needsPublish { await publishCurrentSlice() }
                return
            }

            let snap = pasteboard.snapshot()
            lastChangeCount = snap.changeCount

            if !snap.types.contains(Self.concealedType),
               !snap.types.contains(Self.transientType),
               let text = snap.text,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               entries.first?.fullText != text,
               let preview = Self.makePreview(text) {
                let id = "c\(nextId)"
                nextId += 1
                let at = Int(clock.now().timeIntervalSince1970)
                entries.insert(Entry(id: id, preview: preview, at: at, fullText: text), at: 0)
                if entries.count > Self.maxItems {
                    entries = Array(entries.prefix(Self.maxItems))
                }
                needsPublish = true
            }
        }

        if needsPublish {
            await publishCurrentSlice()
        }
    }

    private func publishCurrentSlice() async {
        guard let hub else { return }
        let items = entries.map { ClipboardItem(id: $0.id, preview: $0.preview, at: $0.at) }
        await hub.publish("clipboard", status: .ok, message: nil, data: ClipboardSlice(items: items))
    }

    private static func makePreview(_ text: String) -> String? {
        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if trimmed.count > maxPreviewLength {
                    return String(trimmed.prefix(maxPreviewLength - 1)) + "…"
                }
                return trimmed
            }
        }
        return nil
    }
}

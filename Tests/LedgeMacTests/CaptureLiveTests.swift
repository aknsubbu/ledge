import AppKit
import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct CaptureLiveTests {
    private static var liveEnabled: Bool {
        ProcessInfo.processInfo.environment["LEDGE_LIVE_TESTS"] == "1"
    }

    @Test(.enabled(if: liveEnabled))
    func testLiveOcrRecognizesLedge123Fixture() async throws {
        let fixtureURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/CaptureOCRLedge123.png")
        let png = try Data(contentsOf: fixtureURL)
        let raw = try await VisionTextRecognizer().recognize(png: png)
        let collapsed = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        #expect(collapsed.contains("Ledge 123"))
    }

    @Test(.enabled(if: liveEnabled))
    func testLiveClipboardPickupAndRestore() async throws {
        let pb = NSPasteboard.general
        let savedItems: [NSPasteboardItem] = (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
        defer {
            pb.clearContents()
            if !savedItems.isEmpty {
                pb.writeObjects(savedItems)
            }
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-live-clip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let hub = Hub(paths: Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot", isDirectory: true)))
        let service = ClipboardService()
        await hub.setServices([service])
        await service.start(hub: hub)
        defer { Task { await service.stop() } }

        _ = await captureWaitSlice(hub, "clipboard") { $0.status == .ok || $0.status == .denied }
        if await hub.snapshot()["clipboard"]?.status == .denied {
            return
        }

        let marker = "ledge-live-marker-\(UUID().uuidString)"
        pb.clearContents()
        pb.setString(marker, forType: .string)

        let deadline = Date().addingTimeInterval(1.5)
        var found = false
        while Date() < deadline {
            if let slice = await hub.snapshot()["clipboard"]?.decoded(ClipboardSlice.self),
               slice.items.contains(where: { $0.preview == marker }) {
                found = true
                break
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        #expect(found)
        await service.stop()
    }

    @Test(.enabled(if: liveEnabled))
    func testLiveScreenCaptureIfGranted() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-live-cap-\(UUID().uuidString)", isDirectory: true)
        let capturesDir = dir.appendingPathComponent("dot/captures", isDirectory: true)
        let tempDir = dir.appendingPathComponent("tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: capturesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let hub = Hub(paths: Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot", isDirectory: true)))
        let grabber = ScreenCaptureKitGrabber()
        let service = CaptureService(
            grabber: grabber,
            recognizer: VisionTextRecognizer(),
            runner: ProcessCommandRunner(),
            pasteboard: SystemPasteboardAdapter(),
            settings: CaptureSettingsFake(),
            clock: SystemClock(),
            capturesDir: capturesDir,
            tempDir: tempDir
        )
        await hub.setServices([service])
        await service.start(hub: hub)
        defer { Task { await service.stop() } }

        if grabber.preflight() {
            let data = try #require(try await service.handle(action: "capture.screen", params: Data("{}".utf8)))
            let res = try JSONDecoder().decode(CaptureScreenResult.self, from: data)
            let bytes = try Data(contentsOf: URL(fileURLWithPath: res.path))
            #expect(bytes.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
        } else {
            let err = await captureThrownError {
                try await service.handle(action: "capture.screen", params: Data("{}".utf8))
            }
            #expect(err?.code == .denied)
        }
    }
}

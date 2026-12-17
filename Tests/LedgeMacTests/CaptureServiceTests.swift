import CoreGraphics
import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct CaptureServiceTests {
    private static func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int) -> Date {
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone.current
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return comps.date!
    }

    @Test func testScreenWritesTimestampedPngAndReturnsPathAndUrl() async throws {
        let now = Self.localDate(2026, 11, 26, 10, 15, 0)
        let h = try CaptureHarness(now: now)
        defer { h.cleanup() }
        await h.start()

        let data = try #require(try await h.call("capture.screen"))
        let res = try JSONDecoder().decode(CaptureScreenResult.self, from: data)
        let expectedFile = h.capturesDir.appendingPathComponent("20261126-101500.png")
        #expect(res.path == expectedFile.path)
        #expect(res.url == "/api/assets/capture/20261126-101500.png")
        #expect(FileManager.default.fileExists(atPath: expectedFile.path))
        #expect(try Data(contentsOf: expectedFile) == h.grabber.pngData)
        #expect(h.grabber.capturedCalls.first?.excludingOwnWindows == true)
        await h.service.stop()
    }

    @Test func capturesAreOwnerOnly() async throws {
        let now = Self.localDate(2026, 11, 26, 10, 15, 0)
        let h = try CaptureHarness(now: now)
        defer { h.cleanup() }
        await h.start()
        let fm = FileManager.default
        try fm.createDirectory(at: h.capturesDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])

        let data = try #require(try await h.call("capture.screen"))
        let res = try JSONDecoder().decode(CaptureScreenResult.self, from: data)

        #expect(try fm.attributesOfItem(atPath: h.capturesDir.path)[.posixPermissions] as? Int == 0o700)
        #expect(try fm.attributesOfItem(atPath: res.path)[.posixPermissions] as? Int == 0o600)
        await h.service.stop()
    }

    @Test func testSameSecondCollisionGetsSuffix() async throws {
        let now = Self.localDate(2026, 11, 26, 10, 15, 0)
        let h = try CaptureHarness(now: now)
        defer { h.cleanup() }
        await h.start()

        let r1 = try JSONDecoder().decode(CaptureScreenResult.self, from: try #require(try await h.call("capture.screen")))
        let r2 = try JSONDecoder().decode(CaptureScreenResult.self, from: try #require(try await h.call("capture.screen")))
        let r3 = try JSONDecoder().decode(CaptureScreenResult.self, from: try #require(try await h.call("capture.screen")))

        #expect(r1.url == "/api/assets/capture/20261126-101500.png")
        #expect(r2.url == "/api/assets/capture/20261126-101500_2.png")
        #expect(r3.url == "/api/assets/capture/20261126-101500_3.png")
        #expect(FileManager.default.fileExists(atPath: r1.path))
        #expect(FileManager.default.fileExists(atPath: r2.path))
        #expect(FileManager.default.fileExists(atPath: r3.path))
        await h.service.stop()
    }

    @Test func testPruningKeepsNewest20AndIgnoresForeignFiles() async throws {
        let now = Self.localDate(2026, 11, 26, 10, 15, 30)
        let h = try CaptureHarness(now: now)
        defer { h.cleanup() }

        // Pre-populate 24 matching files (including a _2 pair at the oldest timestamp) + a foreign file.
        // Plus the new capture makes 25 matching files -> oldest 5 must be deleted, leaving 20 + notes.txt.
        var seeded: [String] = [
            "20261126-101500.png",
            "20261126-101500_2.png",
        ]
        for s in 1...22 {
            seeded.append(String(format: "20261126-1015%02d.png", s))
        }
        for name in seeded {
            try Data("old".utf8).write(to: h.capturesDir.appendingPathComponent(name))
        }
        let notesURL = h.capturesDir.appendingPathComponent("notes.txt")
        try Data("keep me".utf8).write(to: notesURL)

        await h.start()
        _ = try await h.call("capture.screen")

        let remaining = Set(try FileManager.default.contentsOfDirectory(atPath: h.capturesDir.path))
        #expect(remaining.contains("notes.txt"))
        #expect(try Data(contentsOf: notesURL) == Data("keep me".utf8))

        let pngs = remaining.filter { $0.hasSuffix(".png") }
        #expect(pngs.count == 20)
        // Oldest 5 removed: 101500.png, 101500_2.png, 101501.png, 101502.png, 101503.png
        #expect(!pngs.contains("20261126-101500.png"))
        #expect(!pngs.contains("20261126-101500_2.png"))
        #expect(!pngs.contains("20261126-101503.png"))
        // 101504..101522 (19) + 101530 (1) = 20 kept
        #expect(pngs.contains("20261126-101504.png"))
        #expect(pngs.contains("20261126-101530.png"))
        await h.service.stop()
    }

    @Test func testPruningSortsSuffixAfterBareNameAtCutoff() async throws {
        let now = Self.localDate(2026, 11, 26, 10, 15, 30)
        let h = try CaptureHarness(now: now)
        defer { h.cleanup() }

        // 19 newer + pair (101500.png, 101500_2.png) = 21 total after new capture
        var seeded = ["20261126-101500.png", "20261126-101500_2.png"]
        for s in 1...18 {
            seeded.append(String(format: "20261126-1015%02d.png", s))
        }
        for name in seeded {
            try Data("old".utf8).write(to: h.capturesDir.appendingPathComponent(name))
        }

        await h.start()
        _ = try await h.call("capture.screen")

        let remaining = Set(try FileManager.default.contentsOfDirectory(atPath: h.capturesDir.path))
        #expect(remaining.count == 20)
        #expect(!remaining.contains("20261126-101500.png"))
        #expect(remaining.contains("20261126-101500_2.png"))
        await h.service.stop()
    }

    @Test func testCaptureAssetProviderServesOnlyValidNames() async throws {
        let now = Self.localDate(2026, 11, 26, 10, 15, 0)
        let h = try CaptureHarness(now: now)
        defer { h.cleanup() }
        await h.start()

        _ = try await h.call("capture.screen")
        try Data("secret".utf8).write(to: h.rootDir.appendingPathComponent("x.png"))
        try Data("note".utf8).write(to: h.capturesDir.appendingPathComponent("notes.txt"))

        let valid = await h.hub.asset(kind: "capture", id: "20261126-101500.png")
        #expect(valid?.contentType == "image/png")
        #expect(valid?.bytes == h.grabber.pngData)

        #expect(await h.hub.asset(kind: "capture", id: "../x.png") == nil)
        #expect(await h.hub.asset(kind: "capture", id: "notes.txt") == nil)
        #expect(await h.hub.asset(kind: "capture", id: "20261126-101500.png\n") == nil)
        #expect(await h.hub.asset(kind: "capture", id: "20261126-999999.png") == nil)
        await h.service.stop()
    }

    @Test func testScreenDeniedWhenPreflightFalse() async throws {
        let h = try CaptureHarness()
        defer { h.cleanup() }
        h.grabber.preflightResult = false
        await h.start()

        let err = await captureThrownError { try await h.call("capture.screen") }
        #expect(err?.code == .denied)
        #expect(err?.message.contains("Screen Recording") == true)
        #expect(h.grabber.capturedCalls.isEmpty)
        // Asking is what makes macOS show its prompt and list Ledge in System Settings.
        #expect(h.grabber.accessRequests == 1)
        #expect(err?.message.contains("reopen Ledge") == true)
        await h.service.stop()
    }

    @Test func testOcrDeniedWhenPreflightFalse() async throws {
        let h = try CaptureHarness()
        defer { h.cleanup() }
        h.grabber.preflightResult = false
        await h.start()

        let err = await captureThrownError { try await h.call("capture.ocr") }
        #expect(err?.code == .denied)
        #expect(err?.message.contains("Screen Recording") == true)
        #expect(h.runner.calls.isEmpty)
        #expect(h.grabber.accessRequests == 1)
        await h.service.stop()
    }

    @Test func testOcrArgvIsExact() async throws {
        let h = try CaptureHarness { _, args in
            if let path = args.last {
                try Data([0x89, 0x50, 0x4E, 0x47]).write(to: URL(fileURLWithPath: path))
            }
            return CommandResult(status: 0)
        }
        defer { h.cleanup() }
        await h.start()

        _ = try await h.call("capture.ocr")
        let call = try #require(h.runner.calls.first)
        #expect(call.exe == "/usr/sbin/screencapture")
        #expect(call.args.count == 3)
        #expect(call.args[0] == "-i")
        #expect(call.args[1] == "-x")
        #expect(call.args[2].hasPrefix(h.tempDir.path))
        #expect(call.args[2].hasSuffix(".png"))
        #expect(URL(fileURLWithPath: call.args[2]).lastPathComponent.hasPrefix("ledge-ocr-"))
        await h.service.stop()
    }

    @Test func testOcrCancelIsUnavailableAndTempDeleted() async throws {
        // Case 1: user cancels (screencapture exits non-zero or writes nothing)
        let h = try CaptureHarness { _, _ in CommandResult(status: 1) }
        defer { h.cleanup() }
        await h.start()

        let err = await captureThrownError { try await h.call("capture.ocr") }
        #expect(err?.code == .unavailable)
        #expect(err?.message == "Selection cancelled")
        #expect(h.pasteboard.writes.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: h.tempDir.path).isEmpty)

        // Case 2: empty file written
        let h2 = try CaptureHarness { _, args in
            if let path = args.last {
                try Data().write(to: URL(fileURLWithPath: path))
            }
            return CommandResult(status: 0)
        }
        defer { h2.cleanup() }
        await h2.start()

        let err2 = await captureThrownError { try await h2.call("capture.ocr") }
        #expect(err2?.code == .unavailable)
        #expect(err2?.message == "Selection cancelled")
        #expect(try FileManager.default.contentsOfDirectory(atPath: h2.tempDir.path).isEmpty)

        // Case 3: timeout
        let h3 = try CaptureHarness { exe, _ in throw CommandError.timedOut(exe) }
        defer { h3.cleanup() }
        await h3.start()

        let err3 = await captureThrownError { try await h3.call("capture.ocr") }
        #expect(err3?.code == .unavailable)
        #expect(err3?.message == "Selection cancelled")
        #expect(try FileManager.default.contentsOfDirectory(atPath: h3.tempDir.path).isEmpty)

        await h.service.stop()
        await h2.service.stop()
        await h3.service.stop()
    }

    @Test func testOcrCopiesTextToPasteboardAndDeletesTemp() async throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x01])
        let h = try CaptureHarness { _, args in
            if let path = args.last {
                try png.write(to: URL(fileURLWithPath: path))
            }
            return CommandResult(status: 0)
        }
        defer { h.cleanup() }
        h.recognizer.result = .success("  Ledge 123\nsecond line  ")
        await h.start()

        let data = try #require(try await h.call("capture.ocr"))
        let res = try JSONDecoder().decode(CaptureOcrResult.self, from: data)
        #expect(res.text == "Ledge 123\nsecond line")
        #expect(h.pasteboard.writes == ["Ledge 123\nsecond line"])
        #expect(h.recognizer.calls == [png])
        #expect(try FileManager.default.contentsOfDirectory(atPath: h.tempDir.path).isEmpty)
        await h.service.stop()
    }

    @Test func testOcrEmptyTextLeavesPasteboardUntouched() async throws {
        let h = try CaptureHarness { _, args in
            if let path = args.last {
                try Data([0x89, 0x50, 0x4E, 0x47]).write(to: URL(fileURLWithPath: path))
            }
            return CommandResult(status: 0)
        }
        defer { h.cleanup() }
        h.recognizer.result = .success("   \n\t  ")
        await h.start()

        let err = await captureThrownError { try await h.call("capture.ocr") }
        #expect(err?.code == .unavailable)
        #expect(err?.message == "No text found")
        #expect(h.pasteboard.writes.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: h.tempDir.path).isEmpty)
        await h.service.stop()
    }

    @Test func testCapturePickerPrefersNamedThenLargestNonLedge() async throws {
        let main = ScreenInfo(id: 1, name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: .zero, isMain: true)
        let studio = ScreenInfo(id: 2, name: "Studio Display", frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), visibleFrame: .zero, isMain: false)
        let side = ScreenInfo(id: 3, name: "Sidecar", frame: CGRect(x: -1024, y: 0, width: 1024, height: 768), visibleFrame: .zero, isMain: false)

        let h = try CaptureHarness()
        defer { h.cleanup() }
        h.grabber.inventory = CaptureDisplayInventory(screens: [main, studio, side], ledgeScreenIDs: [studio.id])
        await h.start()

        // No target name -> largest non-Ledge (main beats sidecar; studio hosts Ledge)
        _ = try await h.call("capture.screen")
        #expect(h.grabber.capturedCalls.last?.display?.id == main.id)

        // Named target wins even if it hosts Ledge
        h.settings.target = "Studio Display"
        _ = try await h.call("capture.screen")
        #expect(h.grabber.capturedCalls.last?.display?.id == studio.id)

        // Unknown target falls back to largest non-Ledge
        h.settings.target = "Missing Monitor"
        _ = try await h.call("capture.screen")
        #expect(h.grabber.capturedCalls.last?.display?.id == main.id)

        await h.service.stop()
    }

    @Test func testUsesHubPathsCapturesByDefault() async throws {
        let now = Self.localDate(2026, 11, 26, 10, 15, 0)
        let rootDir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-cap-default-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }
        let paths = Paths(appSupport: rootDir, dotLedge: rootDir.appendingPathComponent("dot", isDirectory: true))
        let hub = Hub(paths: paths)
        let grabber = CaptureGrabberFake()
        let service = CaptureService(
            grabber: grabber,
            recognizer: CaptureTextRecognizerFake(),
            runner: FakeCommandRunner(),
            pasteboard: ClipboardPasteboardFake(),
            settings: CaptureSettingsFake(),
            clock: ManualClock(start: now),
            explicitCapturesDir: nil,
            tempDir: rootDir.appendingPathComponent("tmp", isDirectory: true)
        )
        await hub.setServices([service])
        await service.start(hub: hub)

        let data = try #require(try await service.handle(action: "capture.screen", params: Data("{}".utf8)))
        let res = try JSONDecoder().decode(CaptureScreenResult.self, from: data)
        #expect(res.path == paths.captures.appendingPathComponent("20261126-101500.png").path)
        #expect(FileManager.default.fileExists(atPath: res.path))
        await service.stop()
    }

    @Test func testInvalidParamsAndUnknownAction() async throws {
        let h = try CaptureHarness()
        defer { h.cleanup() }
        await h.start()

        #expect(try await h.call("capture.unknown", "{}") == nil)
        let screenErr = await captureThrownError { try await h.call("capture.screen", "{not-json") }
        #expect(screenErr?.code == .badRequest)
        let ocrErr = await captureThrownError { try await h.call("capture.ocr", "{not-json") }
        #expect(ocrErr?.code == .badRequest)
        await h.service.stop()
    }
}

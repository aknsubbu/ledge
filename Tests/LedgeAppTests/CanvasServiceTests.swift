import Foundation
import LedgeCore
import LedgeProto
import Testing
@testable import LedgeApp

@Suite struct CanvasServiceTests {
    private static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aGckAAAAASUVORK5CYII=")!

    @Test func rejectsMalformedAndOversizedInputsWithoutWritingFiles() async throws {
        let rig = await Rig()
        defer { rig.removeFiles() }

        for (input, expected) in [
            ("malformed?", "invalid base64"),
            (Data([0xff, 0xd8, 0xff]).base64EncodedString(), "canvas image is not a PNG"),
            (Data(repeating: 0x01, count: 10 * 1024 * 1024 + 1).base64EncodedString(), "canvas image is too large"),
        ] {
            await #expect(throws: LedgeError(code: .badRequest, message: expected)) { _ = try await rig.save(input) }
        }
        #expect(!FileManager.default.fileExists(atPath: rig.hub.paths.canvas.path))
        #expect(try await rig.service.handle(action: "other", params: Data()) == nil)
    }

    @Test func writesPrivateFilesAndUsesDistinctNamesInTheSameMillisecond() async throws {
        let rig = await Rig()
        defer { rig.removeFiles() }
        async let one = rig.save()
        async let two = rig.save()
        let saved = try await [one, two]

        #expect(saved[0] != saved[1])
        for file in saved {
            #expect(file.deletingLastPathComponent().path == rig.hub.paths.canvas.path)
            #expect(try Data(contentsOf: file) == Self.png)
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        }
    }

    @Test func prunesToTheNewestTwentyCanvasFiles() async throws {
        let rig = await Rig()
        defer { rig.removeFiles() }
        var saved: [URL] = []
        for _ in 0..<25 {
            saved.append(try await rig.save())
            rig.clock.advance(by: .milliseconds(1))
        }

        let onDisk = try FileManager.default.contentsOfDirectory(atPath: rig.hub.paths.canvas.path)
        #expect(Set(onDisk) == Set(saved.suffix(20).map(\.lastPathComponent)))
    }

    private struct Rig {
        let hub: Hub
        let clock = ManualClock()
        let service: CanvasService

        init() async {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-canvas-\(UUID())")
            hub = Hub(paths: Paths(appSupport: root, dotLedge: root.appendingPathComponent("dot")))
            service = CanvasService(clock: clock)
            await service.start(hub: hub)
        }

        func save(_ input: String = CanvasServiceTests.png.base64EncodedString()) async throws -> URL {
            let params = try JSONEncoder().encode(CanvasSaveParams(pngBase64: input))
            let data = try #require(try await service.handle(action: "canvas.save", params: params))
            return URL(fileURLWithPath: try JSONDecoder().decode(CanvasSaveResult.self, from: data).path)
        }

        func removeFiles() { try? FileManager.default.removeItem(at: hub.paths.appSupport) }
    }
}

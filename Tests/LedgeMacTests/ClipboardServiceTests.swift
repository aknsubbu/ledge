import AppKit
import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct ClipboardServiceTests {
    @Test func testStartPublishesLoadingAndBaselineSkipsExisting() async throws {
        let h = try ClipboardHarness(initialChangeCount: 10, initialText: "pre-existing secret")
        defer { h.cleanup() }
        let updates = await h.hub.subscribe()
        await h.start()

        var statuses: [SliceStatus] = []
        for await u in updates where u.name == "clipboard" {
            statuses.append(u.envelope.status)
            if u.envelope.status == .ok { break }
        }
        #expect(statuses.first == .loading)
        let slice = try #require(await h.clipboard())
        #expect(slice.items.isEmpty)
        #expect(h.pasteboard.snapshotReadCount == 0)
        await h.service.stop()
    }

    @Test func testPollIntervalIsHalfSecond() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())
        let baselineReads = h.pasteboard.changeCountReadCount

        // Wait until the poll loop is sleeping on clock.
        let armed = await captureDrive(h.clock, step: .zero) { h.clock.sleeperCount > 0 }
        #expect(armed)

        // 0.4 s should not trigger a read yet.
        h.clock.advance(by: .milliseconds(400))
        try? await Task.sleep(for: .milliseconds(10))
        #expect(h.pasteboard.changeCountReadCount == baselineReads)

        // Remaining 0.1 s (total 0.5 s) triggers one read.
        h.pasteboard.setContent(text: "hello")
        h.clock.advance(by: .milliseconds(100))
        let slice = await h.clipboard { $0.decoded(ClipboardSlice.self)?.items.count == 1 }
        #expect(slice?.items.first?.preview == "hello")
        #expect(h.pasteboard.changeCountReadCount == baselineReads + 1)
        await h.service.stop()
    }

    @Test func testPruningKeepsNewest20() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())

        for i in 1...25 {
            h.pasteboard.setContent(text: "item-\(i)")
            let ok = await captureDrive(h.clock) {
                h.pasteboard.snapshotReadCount == i
            }
            #expect(ok)
            // Let actor publish
            _ = await h.clipboard { $0.decoded(ClipboardSlice.self)?.items.first?.preview == "item-\(i)" }
        }

        let slice = try #require(await h.clipboard())
        #expect(slice.items.count == 20)
        #expect(slice.items.first?.preview == "item-25")
        #expect(slice.items.last?.preview == "item-6")
        await h.service.stop()
    }

    @Test func testConcealedAndTransientItemsSkipped() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())

        h.pasteboard.setContent(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"], text: "hunter2")
        let concealedRead = await captureDrive(h.clock) { h.pasteboard.snapshotReadCount == 1 }
        #expect(concealedRead)

        h.pasteboard.setContent(types: ["public.utf8-plain-text", "org.nspasteboard.TransientType"], text: "transient-token")
        let transientRead = await captureDrive(h.clock) { h.pasteboard.snapshotReadCount == 2 }
        #expect(transientRead)

        h.pasteboard.setContent(types: ["public.utf8-plain-text"], text: "visible")
        let visibleRead = await captureDrive(h.clock) { h.pasteboard.snapshotReadCount == 3 }
        #expect(visibleRead)
        let slice = try #require(await h.clipboard { $0.decoded(ClipboardSlice.self)?.items.count == 1 })
        #expect(slice.items.map(\.preview) == ["visible"])
        await h.service.stop()
    }

    @Test func testPreviewTruncatedTo120WithEllipsis() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())

        let longText = String(repeating: "a", count: 200)
        h.pasteboard.setContent(text: longText)
        _ = await captureDrive(h.clock) { h.pasteboard.snapshotReadCount == 1 }

        let slice = try #require(await h.clipboard { $0.decoded(ClipboardSlice.self)?.items.count == 1 })
        let preview = try #require(slice.items.first?.preview)
        #expect(preview.count == 120)
        #expect(preview == String(repeating: "a", count: 119) + "…")
        await h.service.stop()
    }

    @Test func testPreviewUsesFirstNonEmptyLine() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())

        h.pasteboard.setContent(text: "\n  hello\nworld")
        _ = await captureDrive(h.clock) { h.pasteboard.snapshotReadCount == 1 }

        let slice = try #require(await h.clipboard { $0.decoded(ClipboardSlice.self)?.items.count == 1 })
        #expect(slice.items.first?.preview == "hello")
        await h.service.stop()
    }

    @Test func testNonTextAndWhitespaceOnlySkipped() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())

        h.pasteboard.setContent(types: ["public.png"], text: nil)
        _ = await captureDrive(h.clock) { h.pasteboard.snapshotReadCount == 1 }

        h.pasteboard.setContent(types: ["public.utf8-plain-text"], text: "  \n\t  ")
        _ = await captureDrive(h.clock) { h.pasteboard.snapshotReadCount == 2 }

        h.pasteboard.setContent(types: ["public.utf8-plain-text"], text: "real text")
        let realRead = await captureDrive(h.clock) { h.pasteboard.snapshotReadCount == 3 }
        #expect(realRead)
        let slice = try #require(await h.clipboard { $0.decoded(ClipboardSlice.self)?.items.count == 1 })
        #expect(slice.items.map(\.preview) == ["real text"])
        await h.service.stop()
    }

    @Test func testConsecutiveDuplicatesDeduped() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())

        for (idx, text) in ["A", "A", "B", "A"].enumerated() {
            h.pasteboard.setContent(text: text)
            let readDone = await captureDrive(h.clock) { h.pasteboard.snapshotReadCount == idx + 1 }
            #expect(readDone)
            try? await Task.sleep(for: .milliseconds(10))
        }

        let slice = try #require(await h.clipboard { $0.decoded(ClipboardSlice.self)?.items.count == 3 })
        #expect(slice.items.map(\.preview) == ["A", "B", "A"])
        await h.service.stop()
    }

    @Test func testCopyBackWritesTextMovesToTopWithoutDuplicate() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())

        h.pasteboard.setContent(text: "first")
        _ = await captureDrive(h.clock) { h.pasteboard.snapshotReadCount == 1 }
        _ = await h.clipboard { $0.decoded(ClipboardSlice.self)?.items.count == 1 }

        h.pasteboard.setContent(text: "second")
        _ = await captureDrive(h.clock) { h.pasteboard.snapshotReadCount == 2 }
        let before = try #require(await h.clipboard { $0.decoded(ClipboardSlice.self)?.items.count == 2 })
        #expect(before.items.map(\.preview) == ["second", "first"])

        let firstId = try #require(before.items.last?.id)
        _ = try await h.call("clipboard.copy", #"{"id":"\#(firstId)"}"#)

        #expect(h.pasteboard.writes == ["first"])
        let after = try #require(await h.clipboard { $0.decoded(ClipboardSlice.self)?.items.first?.id == firstId })
        #expect(after.items.map(\.preview) == ["first", "second"])
        #expect(after.items.count == 2)

        // Next poll sees our own changeCount and skips creating a duplicate.
        let readsBefore = h.pasteboard.snapshotReadCount
        h.clock.advance(by: .milliseconds(500))
        try? await Task.sleep(for: .milliseconds(20))
        #expect(h.pasteboard.snapshotReadCount == readsBefore)
        let afterPoll = try #require(await h.clipboard())
        #expect(afterPoll.items.count == 2)
        await h.service.stop()
    }

    @Test func testCopyImagePutsPNGOnPasteboardAndKeepsItOutOfHistory() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())
        let armed = await captureDrive(h.clock, step: .zero) { h.clock.sleeperCount > 0 }
        #expect(armed)
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3])

        // Through the hub, which offers the action to each service in turn.
        let body = Data(#"{"pngBase64":"\#(png.base64EncodedString())"}"#.utf8)
        let reply = try await h.hub.perform(action: "clipboard.copyImage", params: body)

        #expect(reply == Data("{}".utf8))
        #expect(h.pasteboard.imageWrites == [png])
        // The next poll recognises our own change: it does not read the pasteboard back.
        let polls = h.pasteboard.changeCountReadCount
        h.clock.advance(by: .milliseconds(500))
        let polled = await captureDrive(h.clock, step: .zero) { h.pasteboard.changeCountReadCount > polls }
        #expect(polled)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(h.pasteboard.snapshotReadCount == 0)
        #expect(try #require(await h.clipboard()).items.isEmpty)
        await h.service.stop()
    }

    @Test(arguments: [
        "%%%",
        Data("not a png".utf8).base64EncodedString(),
    ])
    func testCopyImageRefusesWhatIsNotAPNG(_ payload: String) async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())

        let err = await captureThrownError { try await h.call("clipboard.copyImage", #"{"pngBase64":"\#(payload)"}"#) }

        #expect(err?.code == .badRequest)
        #expect(h.pasteboard.imageWrites.isEmpty)
        await h.service.stop()
    }

    @Test func testCopyImageRefusesAnOversizedPNG() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) + Data(count: 10 * 1024 * 1024)
        let json = #"{"pngBase64":"\#(png.base64EncodedString())"}"#

        let err = await captureThrownError { try await h.call("clipboard.copyImage", json) }

        #expect(err?.code == .badRequest)
        #expect(h.pasteboard.imageWrites.isEmpty)
        await h.service.stop()
    }

    @Test func testCopyImageThatThePasteboardRefusesIsAnError() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        h.pasteboard.refusesImages = true
        await h.start()
        _ = try #require(await h.clipboard())
        let png = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1])

        let err = await captureThrownError {
            try await h.call("clipboard.copyImage", #"{"pngBase64":"\#(png.base64EncodedString())"}"#)
        }

        #expect(err?.code == .internal)
        await h.service.stop()
    }

    // A private, throwaway pasteboard: the real write code without touching the user's clipboard.
    @Test func testSystemPasteboardPutsAReadableImageInPlaceOfTheOldContents() throws {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString("old", forType: .string)
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg=="))

        let count = SystemPasteboardAdapter.write(png: png, to: pb)

        #expect(count == pb.changeCount)
        #expect(pb.data(forType: .png) == png)
        #expect(pb.string(forType: .string) == nil)
        #expect(NSImage(pasteboard: pb) != nil)
    }

    @Test func testCopyUnknownIdIsNotFound() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())

        let err = await captureThrownError { try await h.call("clipboard.copy", #"{"id":"c999"}"#) }
        #expect(err?.code == .notFound)
        await h.service.stop()
    }

    @Test func testPasteboardAccessDeniedPublishesDenied() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        h.pasteboard.accessState = .denied
        await h.start()

        let env = try #require(await h.slice())
        #expect(env.status == .denied)
        #expect(env.message == "Paste from Other Apps access denied — enable Ledge in System Settings › Privacy & Security › Paste from Other Apps")
        #expect(env.data == nil)
        #expect(h.pasteboard.snapshotReadCount == 0)

        // User grants in System Settings and activates app -> recovers to ok.
        h.pasteboard.accessState = .allowed
        h.activationCont.yield()
        let okEnv = try #require(await h.slice { $0.status == .ok })
        #expect(okEnv.decoded(ClipboardSlice.self)?.items.isEmpty == true)
        await h.service.stop()
    }

    @Test func testStopClearsHistory() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()
        _ = try #require(await h.clipboard())

        h.pasteboard.setContent(text: "ephemeral")
        _ = await captureDrive(h.clock) { h.pasteboard.snapshotReadCount == 1 }
        let slice = try #require(await h.clipboard { $0.decoded(ClipboardSlice.self)?.items.count == 1 })
        let id = try #require(slice.items.first?.id)

        await h.service.stop()

        let err = await captureThrownError { try await h.call("clipboard.copy", #"{"id":"\#(id)"}"#) }
        #expect(err?.code == .notFound)
    }

    @Test func testInvalidParamsAndUnknownAction() async throws {
        let h = try ClipboardHarness()
        defer { h.cleanup() }
        await h.start()

        #expect(try await h.call("clipboard.unknown", "{}") == nil)
        let err = await captureThrownError { try await h.call("clipboard.copy", "{}") }
        #expect(err?.code == .badRequest)
        await h.service.stop()
    }
}

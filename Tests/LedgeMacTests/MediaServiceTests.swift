import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct MediaServiceTests {
    @Test func testArtworkRevStableForIdenticalBytesAndChangesWithTheArt() async throws {
        let fake = MediaProviderFake()
        let h = try MediaHarness(providers: [fake])
        await h.start()

        let bytesA = Data([0xAA, 0xBB, 0xCC])
        let bytesB = Data([0x11, 0x22, 0x33])

        fake.emit(NowPlaying(source: .adapter, state: .playing, app: "com.apple.Music", title: "T1", artwork: bytesA, artworkMime: "image/jpeg", measuredAt: h.clock.now()))
        let s1 = try #require(await h.media { $0.decoded(MediaSlice.self)?.title == "T1" })
        let revA = try #require(s1.artworkRev)

        fake.emit(NowPlaying(source: .adapter, state: .playing, app: "com.apple.Music", title: "T2", artwork: bytesA, artworkMime: "image/jpeg", measuredAt: h.clock.now()))
        let s2 = try #require(await h.media { $0.decoded(MediaSlice.self)?.title == "T2" })
        #expect(s2.artworkRev == revA)

        fake.emit(NowPlaying(source: .adapter, state: .playing, app: "com.apple.Music", title: "T3", artwork: bytesB, artworkMime: "image/png", measuredAt: h.clock.now()))
        let s3 = try #require(await h.media { $0.decoded(MediaSlice.self)?.title == "T3" })
        #expect(s3.artworkRev != nil && s3.artworkRev != revA)

        await h.service.stop()
    }

    // A page left open across a restart only reloads the picture if different art gets a different rev.
    @Test func testArtworkRevStillNamesThePictureAfterARestart() async throws {
        func revInAFreshRun(_ bytes: Data) async throws -> String {
            let fake = MediaProviderFake()
            let h = try MediaHarness(providers: [fake])
            await h.start()
            fake.emit(NowPlaying(source: .adapter, state: .playing, title: "T", artwork: bytes, artworkMime: "image/jpeg", measuredAt: h.clock.now()))
            let s = try #require(await h.media { $0.decoded(MediaSlice.self)?.title == "T" })
            await h.service.stop()
            return try #require(s.artworkRev)
        }
        let first = try await revInAFreshRun(Data([1, 2, 3]))
        let other = try await revInAFreshRun(Data([4, 5, 6]))
        let again = try await revInAFreshRun(Data([1, 2, 3]))
        #expect(other != first)
        #expect(again == first)
    }

    @Test func testArtworkProviderServesOnlyCurrentRev() async throws {
        let fake = MediaProviderFake()
        let h = try MediaHarness(providers: [fake])
        await h.start()

        let bytesA = Data([0x01, 0x02])
        let bytesB = Data([0x03, 0x04])

        fake.emit(NowPlaying(source: .adapter, state: .playing, title: "A", artwork: bytesA, artworkMime: "image/jpeg", measuredAt: h.clock.now()))
        let a = try #require(await h.media { $0.decoded(MediaSlice.self)?.title == "A" })
        let revA = try #require(a.artworkRev)
        let asset1 = try #require(await h.hub.asset(kind: "artwork", id: revA))
        #expect(asset1.bytes == bytesA)
        #expect(asset1.contentType == "image/jpeg")

        fake.emit(NowPlaying(source: .adapter, state: .playing, title: "B", artwork: bytesB, artworkMime: "image/png", measuredAt: h.clock.now()))
        let b = try #require(await h.media { $0.decoded(MediaSlice.self)?.title == "B" })
        let revB = try #require(b.artworkRev)

        #expect(await h.hub.asset(kind: "artwork", id: revA) == nil)
        let asset2 = try #require(await h.hub.asset(kind: "artwork", id: revB))
        #expect(asset2.bytes == bytesB)
        #expect(asset2.contentType == "image/png")

        await h.service.stop()
    }

    @Test func testNoArtworkMeansNilRev() async throws {
        let fake = MediaProviderFake()
        let h = try MediaHarness(providers: [fake])
        await h.start()

        fake.emit(NowPlaying(source: .adapter, state: .playing, title: "NoArt", artwork: nil, measuredAt: h.clock.now()))
        let s = try #require(await h.media { $0.decoded(MediaSlice.self)?.title == "NoArt" })
        #expect(s.artworkRev == nil)
        #expect(await h.hub.asset(kind: "artwork", id: "1") == nil)

        await h.service.stop()
    }

    @Test func testCommandMappingAdapterArgv() async throws {
        let dir = URL(fileURLWithPath: "/fake/adapter", isDirectory: true)
        let streamer = MediaLineStreamFake()
        let runner = FakeCommandRunner()
        let clock = ManualClock()
        let adapter = AdapterProvider(adapterDir: dir, streamer: streamer, runner: runner, clock: clock)

        let scriptPath = dir.appendingPathComponent("mediaremote-adapter.pl").path
        let frameworkPath = dir.appendingPathComponent("MediaRemoteAdapter.framework").path

        let current = NowPlaying(source: .adapter, state: .playing, app: "com.apple.Music", title: "T", shuffle: false, repeatMode: .off, measuredAt: clock.now())
        try await adapter.send(.toggle, current: current)
        try await adapter.send(.next, current: current)
        try await adapter.send(.prev, current: current)
        try await adapter.send(.shuffle, current: current)
        try await adapter.send(.repeat, current: current)

        let calls = runner.calls
        #expect(calls.count == 5)
        #expect(calls[0].exe == "/usr/bin/perl")
        #expect(calls[0].args == [scriptPath, frameworkPath, "send", "2"])
        #expect(calls[1].args == [scriptPath, frameworkPath, "send", "4"])
        #expect(calls[2].args == [scriptPath, frameworkPath, "send", "5"])
        #expect(calls[3].args == [scriptPath, frameworkPath, "shuffle", "3"])
        #expect(calls[4].args == [scriptPath, frameworkPath, "repeat", "3"])

        let allShuffleOn = NowPlaying(source: .adapter, state: .playing, app: "com.apple.Music", title: "T", shuffle: true, repeatMode: .all, measuredAt: clock.now())
        try await adapter.send(.shuffle, current: allShuffleOn)
        try await adapter.send(.repeat, current: allShuffleOn)
        let repeatOne = NowPlaying(source: .adapter, state: .playing, app: "com.apple.Music", title: "T", shuffle: true, repeatMode: .one, measuredAt: clock.now())
        try await adapter.send(.repeat, current: repeatOne)

        let updatedCalls = runner.calls
        #expect(updatedCalls[5].args == [scriptPath, frameworkPath, "shuffle", "1"])
        #expect(updatedCalls[6].args == [scriptPath, frameworkPath, "repeat", "2"])
        #expect(updatedCalls[7].args == [scriptPath, frameworkPath, "repeat", "1"])
    }

    @Test func testAdapterNotSupportedMapsToUnsupported() async throws {
        let dir = URL(fileURLWithPath: "/fake/adapter", isDirectory: true)
        let runner = FakeCommandRunner { _, _ in
            CommandResult(status: 1, stderr: Data("The specified command is not supported by the current now playing application: 4\n".utf8))
        }
        let adapter = AdapterProvider(adapterDir: dir, streamer: MediaLineStreamFake(), runner: runner, clock: ManualClock())
        let current = NowPlaying(source: .adapter, state: .playing, app: "com.brave.Browser", title: "Netflix")
        let err = await macThrownError {
            try await adapter.send(.next, current: current)
            return nil
        }
        #expect(err?.code == .unsupported)
    }

    @Test func testCommandMappingAppleScriptStrings() async throws {
        let scripts = MediaAppleScriptFake()
        let apps = MediaRunningAppFake(running: ["com.apple.Music", "com.spotify.client"])
        let provider = AppleScriptProvider(scripts: scripts, apps: apps, clock: ManualClock())

        let music = NowPlaying(source: .appleScript(bundleId: "com.apple.Music"), state: .playing, app: "com.apple.Music", title: "M")
        try await provider.send(.toggle, current: music)
        try await provider.send(.next, current: music)
        try await provider.send(.prev, current: music)
        try await provider.send(.shuffle, current: music)
        try await provider.send(.repeat, current: music)

        let spotify = NowPlaying(source: .appleScript(bundleId: "com.spotify.client"), state: .playing, app: "com.spotify.client", title: "S")
        try await provider.send(.toggle, current: spotify)
        try await provider.send(.next, current: spotify)
        try await provider.send(.prev, current: spotify)
        try await provider.send(.shuffle, current: spotify)
        try await provider.send(.repeat, current: spotify)

        let calls = scripts.calls
        #expect(calls.count == 10)
        #expect(calls[0] == #"tell application "Music" to playpause"#)
        #expect(calls[1] == #"tell application "Music" to next track"#)
        #expect(calls[2] == #"tell application "Music" to previous track"#)
        #expect(calls[3] == #"tell application "Music" to set shuffle enabled to not shuffle enabled"#)
        #expect(calls[4].contains(#"tell application "Music""#) && calls[4].contains("song repeat"))

        #expect(calls[5] == #"tell application "Spotify" to playpause"#)
        #expect(calls[6] == #"tell application "Spotify" to next track"#)
        #expect(calls[7] == #"tell application "Spotify" to previous track"#)
        #expect(calls[8] == #"tell application "Spotify" to set shuffling to not shuffling"#)
        #expect(calls[9] == #"tell application "Spotify" to set repeating to not repeating"#)
    }

    @Test func testCommandWithoutSourceIsUnavailable() async throws {
        let fake = MediaProviderFake(isAvailable: true)
        let h = try MediaHarness(providers: [fake])
        await h.start()
        _ = await h.media { $0.status == .ok && $0.decoded(MediaSlice.self)?.state == .stopped }

        let err = await macThrownError { try await h.call("media.command", #"{"cmd":"toggle"}"#) }
        #expect(err?.code == .unavailable)

        let bad = await macThrownError { try await h.call("media.command", #"{"cmd":"bogus"}"#) }
        #expect(bad?.code == .badRequest)
        #expect(try await h.call("audio.setVolume", #"{"value":0.5}"#) == nil)

        await h.service.stop()
    }

    @Test func testIdleWithNoProvidersIsUnavailableNoSupportedPlayer() async throws {
        let fake = MediaProviderFake(isAvailable: false)
        let h = try MediaHarness(providers: [fake])
        await h.start()

        let env = try #require(await h.slice { $0.status != .loading })
        #expect(env.status == .unavailable)
        #expect(env.message == "No supported player")

        await h.service.stop()
    }

    @Test func testIdleWithAvailableProviderIsStoppedOk() async throws {
        let fake = MediaProviderFake(isAvailable: true)
        let h = try MediaHarness(providers: [fake])
        await h.start()

        let env = try #require(await h.slice { $0.status != .loading })
        #expect(env.status == .ok)
        let s = try #require(env.decoded(MediaSlice.self))
        #expect(s.state == .stopped)

        await h.service.stop()
    }

    @Test(.enabled(if: MediaFeatureFlags.adapterEnabled))
    func testVendoredLicenseFilePresent() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let vendorDir = root.appendingPathComponent("vendor/mediaremote-adapter", isDirectory: true)
        let license = try String(contentsOf: vendorDir.appendingPathComponent("LICENSE"), encoding: .utf8)
        let pin = try String(contentsOf: vendorDir.appendingPathComponent("PIN.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)

        #expect(license.contains("BSD 3-Clause License"))
        #expect(license.contains("Jonas van den Berg"))
        #expect(pin == "2ef957c736256cee7905c9f3f1c7e279087bf195")
        #expect(FileManager.default.fileExists(atPath: vendorDir.appendingPathComponent("mediaremote-adapter.pl").path))
        #expect(FileManager.default.fileExists(atPath: vendorDir.appendingPathComponent("MediaRemoteAdapter.framework").path))
        #expect(FileManager.default.fileExists(atPath: vendorDir.appendingPathComponent("MediaRemoteAdapterTestClient").path))
    }
}

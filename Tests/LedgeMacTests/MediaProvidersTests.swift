import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeMac

@Suite struct MediaProvidersTests {
    private static let fakeAdapterDir = URL(fileURLWithPath: "/fake/mediaremote-adapter", isDirectory: true)

    private func fixtureURL(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
            .appendingPathComponent(name)
    }

    // MARK: Adapter parsing

    @Test func testRecordedAdapterLinesParseToNowPlaying() throws {
        let raw = try String(contentsOf: fixtureURL("MediaStream.jsonl"), encoding: .utf8)
        let lines = raw.split(separator: "\n", omittingEmptySubsequences: true)
        #expect(lines.count == 5)

        var parser = AdapterStreamParser()
        var parsed: [NowPlaying] = []
        for line in lines {
            let maybeItem = parser.parse(line: Data(line.utf8), fallbackNow: Date(timeIntervalSince1970: 1_700_000_000))
            let item = try #require(maybeItem)
            parsed.append(item)
        }

        let first = parsed[0]
        #expect(first.source == .adapter)
        #expect(first.state == .playing)
        #expect(first.app == "com.brave.Browser")
        #expect(first.title == "Netflix")
        #expect(first.artist == nil)
        #expect(first.album == nil)
        #expect(first.duration == 3250.708333)
        #expect(first.elapsed == 2258.838)
        #expect(first.can == MediaCan(next: false, prev: false, shuffle: false, repeat: false))

        #expect(parsed[1].state == .paused)
        #expect(parsed[2].state == .paused)
        #expect(parsed[3].state == .playing)
        #expect(parsed[4].state == .playing)
    }

    @Test func testDiffLineMergesIntoPreviousState() throws {
        var parser = AdapterStreamParser()
        let full = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","title":"Track 1","artist":"Artist A","album":"Album X","duration":240.0,"elapsedTime":10.0,"playing":true,"shuffleMode":3,"repeatMode":2,"timestamp":"2026-11-26T20:34:48Z"}}"#
        let diff = #"{"type":"data","diff":true,"payload":{"playing":false,"elapsedTime":25.5,"artist":null}}"#

        let firstMaybe = parser.parse(line: Data(full.utf8), fallbackNow: Date())
        let first = try #require(firstMaybe)
        #expect(first.title == "Track 1")
        #expect(first.artist == "Artist A")
        #expect(first.shuffle == true)
        #expect(first.repeatMode == .one)

        let secondMaybe = parser.parse(line: Data(diff.utf8), fallbackNow: Date())
        let second = try #require(secondMaybe)
        #expect(second.state == .paused)
        #expect(second.title == "Track 1")
        #expect(second.artist == nil)
        #expect(second.album == "Album X")
        #expect(second.duration == 240.0)
        #expect(second.elapsed == 25.5)
    }

    @Test func testPlayingFalseWithTitleIsPaused() throws {
        var parser = AdapterStreamParser()
        let pausedLine = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","title":"Song","playing":false}}"#
        let stoppedLine = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","playing":true}}"#

        let pausedMaybe = parser.parse(line: Data(pausedLine.utf8), fallbackNow: Date())
        let paused = try #require(pausedMaybe)
        #expect(paused.state == .paused)
        #expect(paused.title == "Song")

        let stoppedMaybe = parser.parse(line: Data(stoppedLine.utf8), fallbackNow: Date())
        let stopped = try #require(stoppedMaybe)
        #expect(stopped.state == .stopped)
        #expect(stopped.title == nil)
    }

    @Test func testMalformedLineIsSkippedNotFatal() throws {
        var parser = AdapterStreamParser()
        #expect(parser.parse(line: Data("not-json".utf8), fallbackNow: Date()) == nil)
        #expect(parser.parse(line: Data("{".utf8), fallbackNow: Date()) == nil)
        let valid = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","title":"After Bad","playing":true}}"#
        let itemMaybe = parser.parse(line: Data(valid.utf8), fallbackNow: Date())
        let item = try #require(itemMaybe)
        #expect(item.title == "After Bad")
    }

    // MARK: Backoff & Restart

    @Test func testBackoffScheduleIs1_2_4_8_16_30_30() {
        var b = Backoff()
        let values = (0..<7).map { _ in b.next() }
        #expect(values == [1, 2, 4, 8, 16, 30, 30])
    }

    @Test func testBackoffResetsAfterValidLine() async throws {
        let clock = ManualClock()
        let streamer = MediaLineStreamFake()
        let runner = FakeCommandRunner()
        let provider = AdapterProvider(adapterDir: Self.fakeAdapterDir, streamer: streamer, runner: runner, clock: clock)

        // Attempt 1 exits immediately -> waits 1s.
        streamer.enqueueImmediate(lines: [])
        // Attempt 2 exits immediately -> waits 2s.
        streamer.enqueueImmediate(lines: [])
        // Attempt 3 yields a valid line (resets backoff!) then exits -> waits 1s again!
        let valid = Data(#"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","title":"Song","playing":true}}"#.utf8)
        streamer.enqueueImmediate(lines: [valid])
        // Attempt 4 stays open until stop.
        let c4 = streamer.enqueueStream()

        await provider.start()
        #expect(await macDrive(clock, step: .seconds(1)) { streamer.startCount == 2 })
        #expect(await macDrive(clock, step: .seconds(1)) { clock.sleeperCount > 0 && streamer.startCount == 2 })
        clock.advance(by: .seconds(1)) // only 1s elapsed of 2s wait
        try await Task.sleep(for: .milliseconds(10))
        #expect(streamer.startCount == 2)
        clock.advance(by: .seconds(1)) // now 2s elapsed -> attempt 3 starts and emits valid line (resets backoff)
        #expect(await macWaitCondition { clock.sleeperCount > 0 && streamer.startCount == 3 })
        clock.advance(by: .seconds(1)) // reset backoff means 1s is enough for attempt 4!
        #expect(await macWaitCondition { streamer.startCount == 4 })

        c4.finish()
        await provider.stop()
    }

    @Test func testAdapterRestartsAfterExitUsingBackoff() async throws {
        let clock = ManualClock()
        let streamer = MediaLineStreamFake()
        let runner = FakeCommandRunner()
        // No re-asking here: its timer would look like the restart delay this test steps through.
        let provider = AdapterProvider(adapterDir: Self.fakeAdapterDir, streamer: streamer, runner: runner, clock: clock, recheckDelays: [])

        let c1 = streamer.enqueueStream()
        let c2 = streamer.enqueueStream()
        let c3 = streamer.enqueueStream()

        await provider.start()
        #expect(await macWaitCondition { streamer.startCount == 1 })
        c1.finish()
        #expect(await macWaitCondition { clock.sleeperCount > 0 })
        clock.advance(by: .seconds(1))
        #expect(await macWaitCondition { streamer.startCount == 2 })

        c2.finish()
        #expect(await macWaitCondition { clock.sleeperCount > 0 })
        clock.advance(by: .seconds(1))
        try await Task.sleep(for: .milliseconds(10))
        #expect(streamer.startCount == 2)
        clock.advance(by: .seconds(1))
        #expect(await macWaitCondition { streamer.startCount == 3 })

        c3.finish()
        await provider.stop()
    }

    // MARK: AppleScript provider

    // The other tests treat the scripts as text, so compile them for real. Compiling sends nothing to the player.
    @Test(arguments: [AppleScriptProvider.musicBundleId, AppleScriptProvider.spotifyBundleId])
    func testPlayerScriptsCompile(bundleId: String) throws {
        let commands: [MediaCommand] = [.toggle, .next, .prev, .shuffle, .repeat]
        var sources = commands.compactMap { AppleScriptProvider.commandScript(for: bundleId, command: $0) }
        sources.append(try #require(AppleScriptProvider.queryScript(for: bundleId)))
        let spotifyMissing = !FileManager.default.fileExists(atPath: "/Applications/Spotify.app")
        if bundleId == AppleScriptProvider.spotifyBundleId && spotifyMissing {
            // Without Spotify its words are unknown. Compiled against Music they read as plain variables,
            // which still catches a script that AppleScript cannot parse.
            sources = [sources.last!.replacingOccurrences(of: #""Spotify""#, with: #""Music""#)]
        }

        let output = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-\(UUID().uuidString).scpt")
        defer { try? FileManager.default.removeItem(at: output) }
        for source in sources {
            let compiler = Process()
            compiler.executableURL = URL(fileURLWithPath: "/usr/bin/osacompile")
            compiler.arguments = ["-o", output.path, "-e", source]
            let errors = Pipe()
            compiler.standardError = errors
            try compiler.run()
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            compiler.waitUntilExit()
            #expect(compiler.terminationStatus == 0, "\(message)\n\(source)")
        }
    }


    @Test func testAppleScriptOutputParsingWithCommasQuotesAndUnicode() throws {
        let title = #"He said "hi", ok — 東京, vol. 2"#
        let artist = #"A, "B" — C"#
        let album = #"Live "2026", 大阪"#
        let line = ["playing", title, artist, album, "42.5", "195.0", "true", "all"].joined(separator: "\u{001F}")
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let item = try #require(AppleScriptProvider.parseOutput(line, bundleId: "com.apple.Music", now: now))
        #expect(item.source == .appleScript(bundleId: "com.apple.Music"))
        #expect(item.state == .playing)
        #expect(item.app == "com.apple.Music")
        #expect(item.title == title)
        #expect(item.artist == artist)
        #expect(item.album == album)
        #expect(item.elapsed == 42.5)
        #expect(item.duration == 195.0)
        #expect(item.shuffle == true)
        #expect(item.repeatMode == .all)
        #expect(item.artwork == nil)
    }

    @Test func testSpotifyDurationMillisecondsConverted() throws {
        let line = ["paused", "Weightless", "Marconi Union", "Weightless", "84.2", "480000", "false", "false"].joined(separator: "\u{001F}")
        let item = try #require(AppleScriptProvider.parseOutput(line, bundleId: "com.spotify.client", now: Date()))
        #expect(item.state == .paused)
        #expect(item.duration == 480.0)
        #expect(item.elapsed == 84.2)
        #expect(item.shuffle == false)
        #expect(item.repeatMode == .off)
    }

    @Test func testAppleScriptPolledOnlyWhileAppRunning() async throws {
        let clock = ManualClock()
        let scripts = MediaAppleScriptFake()
        let apps = MediaRunningAppFake(running: [])
        let provider = AppleScriptProvider(scripts: scripts, apps: apps, clock: clock)

        await provider.start()
        for _ in 0..<10 {
            _ = await macWaitCondition { clock.sleeperCount > 0 }
            clock.advance(by: .seconds(1))
        }
        #expect(scripts.calls.isEmpty)

        apps.setRunning("com.apple.Music", true)
        #expect(await macWaitCondition { clock.sleeperCount > 0 })
        clock.advance(by: .seconds(1))
        #expect(await macWaitCondition { !scripts.calls.isEmpty })
        await provider.stop()
    }

    // Each poll talks to the player on the main thread, so rest while the adapter already has the song.
    @Test func testAppleScriptRestsWhileTheAdapterHasASong() async throws {
        let clock = ManualClock()
        let streamer = MediaLineStreamFake()
        let adapter = AdapterProvider(adapterDir: Self.fakeAdapterDir, streamer: streamer, runner: FakeCommandRunner(), clock: clock)
        let scripts = MediaAppleScriptFake { _ in "stopped" }
        let scriptProvider = AppleScriptProvider(scripts: scripts, apps: MediaRunningAppFake(running: ["com.apple.Music"]), clock: clock)
        let stream = streamer.enqueueStream()
        let h = try MediaHarness(providers: [adapter, scriptProvider])
        await h.start()
        #expect(await macWaitCondition { !scripts.calls.isEmpty })

        stream.yield(Data(#"{"type":"data","diff":false,"payload":{"title":"Song","playing":true}}"#.utf8))
        _ = try #require(await h.media { $0.status == .ok && $0.decoded(MediaSlice.self)?.title == "Song" })
        try await Task.sleep(for: .milliseconds(50))
        let before = scripts.calls.count
        for _ in 0..<5 {
            _ = await macWaitCondition({ clock.sleeperCount > 0 }, within: 0.2)
            clock.advance(by: .seconds(1))
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(scripts.calls.count == before)

        // The adapter stops reporting a song: the fallback takes over again.
        stream.yield(Data(#"{"type":"data","diff":false,"payload":{}}"#.utf8))
        #expect(await macWaitCondition {
            clock.advance(by: .seconds(1))
            return scripts.calls.count > before
        })

        stream.finish()
        await h.service.stop()
    }

    @Test func testAppleScriptDeniedMapsToDeniedWhileAdapterStillServes() async throws {
        let clock = ManualClock()
        let streamer = MediaLineStreamFake()
        let runner = FakeCommandRunner()
        let adapter = AdapterProvider(adapterDir: Self.fakeAdapterDir, streamer: streamer, runner: runner, clock: clock)

        let scripts = MediaAppleScriptFake { _ in
            throw LedgeError(code: .denied, message: "Not authorized to send Apple events to Music.")
        }
        let apps = MediaRunningAppFake(running: ["com.apple.Music"])
        let scriptProvider = AppleScriptProvider(scripts: scripts, apps: apps, clock: clock)

        let streamCont = streamer.enqueueStream()
        let h = try MediaHarness(providers: [adapter, scriptProvider])
        await h.start()

        // Initially adapter has nothing and Music threw .denied -> slice reports denied naming Music.
        let deniedEnv = try #require(await h.slice { $0.status == .denied })
        #expect(deniedEnv.message == "Automation access denied — allow Ledge to control Music in System Settings › Privacy & Security › Automation")

        // Now adapter emits a playing track -> unaffected adapter still serves ok!
        let line = Data(#"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.brave.Browser","title":"Netflix","playing":true,"duration":100,"elapsedTime":10}}"#.utf8)
        streamCont.yield(line)

        let okSlice = try #require(await h.media { $0.status == .ok && $0.decoded(MediaSlice.self)?.title == "Netflix" })
        #expect(okSlice.state == .playing)
        #expect(okSlice.app == "com.brave.Browser")

        streamCont.finish()
        await h.service.stop()
    }

    @Test func testAdapterFetchesArtworkViaGetWhenStreamOmitsIt() async throws {
        let clock = ManualClock()
        let streamer = MediaLineStreamFake()
        let artBytes = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let b64 = artBytes.base64EncodedString()
        let runner = FakeCommandRunner { _, args in
            if args.contains("get") {
                let json = #"{"bundleIdentifier":"com.apple.Music","title":"Song","playing":true,"artworkData":"\#(b64)","artworkMimeType":"image/jpeg"}"#
                return CommandResult(status: 0, stdout: Data(json.utf8))
            }
            return CommandResult(status: 0)
        }
        let provider = AdapterProvider(adapterDir: Self.fakeAdapterDir, streamer: streamer, runner: runner, clock: clock)
        let cont = streamer.enqueueStream()
        let h = try MediaHarness(providers: [provider])
        await h.start()

        cont.yield(Data(#"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","title":"Song","playing":true,"contentItemIdentifier":"id-1"}}"#.utf8))

        let s = try #require(await h.media { $0.status == .ok && $0.decoded(MediaSlice.self)?.artworkRev != nil })
        let rev = try #require(s.artworkRev)
        #expect(s.title == "Song")
        let asset = try #require(await h.hub.asset(kind: "artwork", id: rev))
        #expect(asset.bytes == artBytes)
        #expect(asset.contentType == "image/jpeg")

        cont.finish()
        await h.service.stop()
    }

    // Seen on a restart: the stream opened with nothing while Music was playing, and stayed silent until
    // Music's next event.
    @Test func testAdapterAsksAgainWhenTheStreamSaysNothingIsPlaying() async throws {
        let clock = ManualClock()
        let streamer = MediaLineStreamFake()
        let runner = FakeCommandRunner { _, args in
            guard args.contains("get") else { return CommandResult(status: 0) }
            let json = #"{"bundleIdentifier":"com.apple.Music","title":"Song","playing":true}"#
            return CommandResult(status: 0, stdout: Data(json.utf8))
        }
        let provider = AdapterProvider(adapterDir: Self.fakeAdapterDir, streamer: streamer, runner: runner, clock: clock)
        let cont = streamer.enqueueStream()
        let h = try MediaHarness(providers: [provider])
        await h.start()

        cont.yield(Data(#"{"type":"data","diff":false,"payload":{}}"#.utf8))
        #expect(await macDrive(clock, step: .seconds(1)) { runner.calls.contains { $0.args.contains("get") } })
        let s = try #require(await h.media { $0.status == .ok && $0.decoded(MediaSlice.self)?.title == "Song" })
        #expect(s.state == .playing)

        cont.finish()
        await h.service.stop()
    }

    @Test func testAdapterStopsAskingAfterAFewTriesWhenNothingPlays() async throws {
        let clock = ManualClock()
        let streamer = MediaLineStreamFake()
        let runner = FakeCommandRunner { _, args in
            CommandResult(status: 0, stdout: args.contains("get") ? Data("null".utf8) : Data())
        }
        let provider = AdapterProvider(adapterDir: Self.fakeAdapterDir, streamer: streamer, runner: runner, clock: clock)
        let cont = streamer.enqueueStream()
        await provider.start()

        @Sendable func asked() -> Int { runner.calls.filter { $0.args.last == "get" }.count }
        #expect(await macDrive(clock, step: .seconds(16)) { asked() == 5 })
        clock.advance(by: .seconds(600))
        try await Task.sleep(for: .milliseconds(20))
        #expect(asked() == 5)

        cont.finish()
        await provider.stop()
    }

    // Right after a song changes its artwork is often not ready; it arrives a fraction of a second later.
    @Test func testAdapterAsksAgainWhenANewSongsArtworkIsNotReadyYet() async throws {
        let clock = ManualClock()
        let streamer = MediaLineStreamFake()
        let artBytes = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let b64 = artBytes.base64EncodedString()
        let gets = MediaProbeCounter()
        let runner = FakeCommandRunner { _, args in
            guard args.contains("get") else { return CommandResult(status: 0) }
            let art = gets.next() == 1 ? "" : #","artworkData":"\#(b64)","artworkMimeType":"image/jpeg""#
            let json = #"{"bundleIdentifier":"com.apple.Music","title":"Song","playing":true,"contentItemIdentifier":"id-1"\#(art)}"#
            return CommandResult(status: 0, stdout: Data(json.utf8))
        }
        let provider = AdapterProvider(adapterDir: Self.fakeAdapterDir, streamer: streamer, runner: runner, clock: clock)
        let cont = streamer.enqueueStream()
        let h = try MediaHarness(providers: [provider])
        await h.start()

        cont.yield(Data(#"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","title":"Song","playing":true,"contentItemIdentifier":"id-1"}}"#.utf8))

        // The title shows at once, without waiting for the artwork.
        _ = try #require(await h.media { $0.status == .ok && $0.decoded(MediaSlice.self)?.title == "Song" })
        #expect(await macWaitCondition { clock.sleeperCount > 0 })
        clock.advance(by: .seconds(1))

        let s = try #require(await h.media { $0.status == .ok && $0.decoded(MediaSlice.self)?.artworkRev != nil })
        let rev = try #require(s.artworkRev)
        #expect(s.title == "Song")
        #expect(await h.hub.asset(kind: "artwork", id: rev)?.bytes == artBytes)

        cont.finish()
        await h.service.stop()
    }

    // A song that has no artwork at all must not be asked about forever.
    @Test func testAdapterStopsAskingForArtworkThatNeverArrives() async throws {
        let clock = ManualClock()
        let streamer = MediaLineStreamFake()
        let gets = MediaProbeCounter()
        let runner = FakeCommandRunner { _, args in
            if args.contains("get") { _ = gets.next() }
            return CommandResult(status: 0)
        }
        let provider = AdapterProvider(adapterDir: Self.fakeAdapterDir, streamer: streamer, runner: runner, clock: clock)
        let cont = streamer.enqueueStream()
        await provider.start()
        cont.yield(Data(#"{"type":"data","diff":false,"payload":{"title":"Silent","playing":true}}"#.utf8))

        for _ in 0..<10 {
            guard await macWaitCondition({ clock.sleeperCount > 0 }, within: 0.3) else { break }
            clock.advance(by: .seconds(10))
        }
        #expect(gets.value == 5)   // once at the change, then four more tries

        cont.finish()
        await provider.stop()
    }

    @Test func testAdapterTestFailureMakesProviderUnavailable() async throws {
        let clock = ManualClock()
        let streamer = MediaLineStreamFake()
        let runner = FakeCommandRunner { _, args in
            if args.contains("test") { return CommandResult(status: 1) }
            return CommandResult(status: 0)
        }
        let provider = AdapterProvider(adapterDir: Self.fakeAdapterDir, streamer: streamer, runner: runner, clock: clock)
        let h = try MediaHarness(providers: [provider])
        await h.start()

        let env = try #require(await h.slice { $0.status == .unavailable })
        #expect(env.message == "No supported player")
        #expect(streamer.startCount == 0)

        await h.service.stop()
    }

    // Each self-test briefly registers a fake player with macOS, so a helper that never works is not retried forever.
    @Test func testAdapterTestIsNotRetriedForever() async throws {
        let clock = ManualClock()
        let probes = MediaProbeCounter()
        let runner = FakeCommandRunner { _, args in
            if args.contains("test") { _ = probes.next() }
            return CommandResult(status: 1)
        }
        let provider = AdapterProvider(adapterDir: Self.fakeAdapterDir, streamer: MediaLineStreamFake(), runner: runner, clock: clock)
        await provider.start()

        for _ in 0..<12 {
            guard await macWaitCondition({ clock.sleeperCount > 0 }, within: 0.3) else { break }
            clock.advance(by: .seconds(30))
        }
        #expect(probes.value == 6)   // at launch, then after 1, 2, 4, 8 and 16 seconds
        #expect(!provider.isAvailable)

        await provider.stop()
    }

    // The self-test can fail once (seen at launch) and pass a moment later.
    @Test func testAdapterTestIsRetriedAfterAFailure() async throws {
        let clock = ManualClock()
        let streamer = MediaLineStreamFake()
        let probes = MediaProbeCounter()
        let runner = FakeCommandRunner { _, args in
            if args.contains("test") { return CommandResult(status: probes.next() == 1 ? 1 : 0) }
            return CommandResult(status: 0)
        }
        let provider = AdapterProvider(adapterDir: Self.fakeAdapterDir, streamer: streamer, runner: runner, clock: clock)
        let stream = streamer.enqueueStream()

        await provider.start()
        #expect(await macWaitCondition { clock.sleeperCount > 0 })
        #expect(streamer.startCount == 0)
        #expect(!provider.isAvailable)

        clock.advance(by: .seconds(1))
        #expect(await macWaitCondition { streamer.startCount == 1 })
        #expect(provider.isAvailable)

        stream.finish()
        await provider.stop()
    }
}

private final class MediaProbeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int { lock.withLock { count += 1; return count } }
    var value: Int { lock.withLock { count } }
}

private func macWaitCondition(_ condition: @Sendable () -> Bool, within seconds: TimeInterval = 3) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

import Foundation
import Testing
import LedgeProto
@testable import LedgeMac

@Suite struct MediaMergeTests {
    @Test func testAdapterPreferredWhenTitlePresent() {
        let adapter = NowPlaying(source: .adapter, state: .playing, app: "com.brave.Browser", title: "Netflix")
        let script = NowPlaying(source: .appleScript(bundleId: "com.apple.Music"), state: .playing, app: "com.apple.Music", title: "Music Track")
        let merged = MediaMerge.merge(adapter: adapter, script: script)
        #expect(merged?.source == .adapter)
        #expect(merged?.title == "Netflix")
    }

    @Test func testScriptUsedWhenAdapterHasNoTitle() {
        let adapter = NowPlaying(source: .adapter, state: .stopped, app: "com.brave.Browser", title: nil)
        let script = NowPlaying(source: .appleScript(bundleId: "com.apple.Music"), state: .playing, app: "com.apple.Music", title: "Music Track")
        let merged = MediaMerge.merge(adapter: adapter, script: script)
        #expect(merged?.source == .appleScript(bundleId: "com.apple.Music"))
        #expect(merged?.title == "Music Track")
    }

    @Test func testNilWhenBothEmpty() {
        let adapter = NowPlaying(source: .adapter, state: .stopped, title: nil)
        let script = NowPlaying(source: .appleScript(bundleId: "com.apple.Music"), state: .stopped, title: "")
        #expect(MediaMerge.merge(adapter: nil, script: nil) == nil)
        #expect(MediaMerge.merge(adapter: adapter, script: script) == nil)
    }

    @Test func testPositionTickDoesNotRepublishUnlessSeek() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let prev = NowPlaying(source: .adapter, state: .playing, app: "com.apple.Music", title: "Song", elapsed: 100, duration: 300, measuredAt: t0)

        let t5 = t0.addingTimeInterval(5)
        let tick = NowPlaying(source: .adapter, state: .playing, app: "com.apple.Music", title: "Song", elapsed: 105.3, duration: 300, measuredAt: t5)
        #expect(MediaMerge.shouldPublish(previous: prev, next: tick, now: t5) == false)

        let seek = NowPlaying(source: .adapter, state: .playing, app: "com.apple.Music", title: "Song", elapsed: 108.0, duration: 300, measuredAt: t5)
        #expect(MediaMerge.shouldPublish(previous: prev, next: seek, now: t5) == true)
    }

    @Test func testElapsedNormalizedToPublishTime() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t10 = t0.addingTimeInterval(10)

        let playing = NowPlaying(source: .adapter, state: .playing, title: "Song", elapsed: 100, duration: 300, measuredAt: t0)
        #expect(MediaMerge.normalizedElapsed(for: playing, at: t10) == 110)

        let paused = NowPlaying(source: .adapter, state: .paused, title: "Song", elapsed: 100, duration: 300, measuredAt: t0)
        #expect(MediaMerge.normalizedElapsed(for: paused, at: t10) == 100)
    }
}

import Foundation
import Testing
@testable import LedgeProto

struct FixtureRoundTripTests {
    /// decode -> encode -> canonical compare, reporting the fixture path on failure.
    static func roundTrip<T: Codable>(_ type: T.Type, _ path: String, _ data: Data) {
        do {
            let value = try JSONDecoder().decode(T.self, from: data)
            let out = try JSONEncoder().encode(value)
            let a = try canonicalJSON(out), b = try canonicalJSON(data)
            #expect(a == b, "re-encoded \(path) differs\n out: \(a)\n  in: \(b)")
        } catch {
            Issue.record("\(path): \(error)")
        }
    }

    static func slice<D: Codable & Sendable>(_ d: D.Type) -> (String, Data) -> Void {
        { p, data in roundTrip(SliceEnvelope<D>.self, p, data) }
    }

    static let sliceDecoders: [String: (String, Data) -> Void] = [
        "system": slice(SystemSlice.self), "procs": slice(ProcsSlice.self), "servers": slice(ServersSlice.self),
        "repos": slice(ReposSlice.self), "claude": slice(ClaudeSlice.self), "usage": slice(UsageSlice.self),
        "calendar": slice(CalendarSlice.self), "reminders": slice(RemindersSlice.self),
        "weather": slice(WeatherSlice.self), "power": slice(PowerSlice.self), "media": slice(MediaSlice.self),
        "audio": slice(AudioSlice.self), "display": slice(DisplaySlice.self), "focus": slice(FocusSlice.self),
        "windows": slice(WindowsSlice.self), "clipboard": slice(ClipboardSlice.self),
        "camera": slice(CameraSlice.self), "permissions": slice(PermissionsSlice.self),
        "layout": slice(LayoutSlice.self), "settings": slice(SettingsSlice.self), "modes": slice(ModesSlice.self),
        "appinfo": slice(AppInfoSlice.self), "note": slice(NoteSlice.self), "timer": slice(TimerSlice.self),
        "lan": slice(LanSlice.self),
    ]

    @Test func testEverySliceHasADecoder() {
        #expect(Self.sliceDecoders.count == 25)
    }

    @Test func testEveryFixtureDecodesAndReencodes() throws {
        let files = try FixtureLoader.files("slices")
        #expect(files.count >= 25 * 2, "expected at least ok + one non-ok per slice")
        var seen = Set<String>()
        for (path, data) in files {
            let parts = path.split(separator: "/").map(String.init)   // fixtures/slices/<name>/<variant>.json
            let name = parts[parts.count - 2]
            guard let decode = Self.sliceDecoders[name] else { Issue.record("no decoder for slice dir \(name)"); continue }
            decode(path, data)
            seen.insert(name)
        }
        #expect(seen == Set(Self.sliceDecoders.keys))
    }

    @Test func testHookAndReplyFixturesRoundTrip() throws {
        let files = try FixtureLoader.files("hooks")
        #expect(files.count >= 10)
        for (path, data) in files {
            if path.contains(".reply.") { Self.roundTrip(HookReply.self, path, data) }
            else { Self.roundTrip(HookIngest.self, path, data) }
        }
    }

    @Test func testStatuslineFixturesRoundTripThroughIngestEnvelope() throws {
        let files = try FixtureLoader.files("statusline")
        #expect(files.count >= 4)
        for (path, data) in files {
            // Raw stdin payload is opaque to the ingest envelope: nothing may be lost.
            let payload = try JSONDecoder().decode(JSONValue.self, from: data)
            let ingest = StatuslineIngest(v: 1, payload: payload, claudePid: 123, tty: "ttys001", ts: 1)
            let out = try JSONEncoder().encode(ingest)
            let back = try JSONDecoder().decode(StatuslineIngest.self, from: out)
            #expect(try canonicalJSON(JSONEncoder().encode(back.payload)) == canonicalJSON(data), "\(path)")
        }
    }

    @Test func testEnvelopeFixturesRoundTrip() throws {
        let files = try FixtureLoader.files("envelopes")
        #expect(files.count >= 4)
        for (path, data) in files {
            let type = ((path as NSString).lastPathComponent).split(separator: ".").first.map(String.init)
            switch type {
            case "Snapshot": Self.roundTrip(Snapshot.self, path, data)
            case "SliceEvent": Self.roundTrip(SliceEvent.self, path, data)
            case "ActionFailure": Self.roundTrip(ActionFailure.self, path, data)
            default: Issue.record("unknown envelope fixture \(path)")
            }
        }
    }

    @Test func testFixtureDirsContainOnlyJSON() {
        #expect(FixtureLoader.strayFiles().isEmpty, "non-JSON files: \(FixtureLoader.strayFiles())")
    }
}

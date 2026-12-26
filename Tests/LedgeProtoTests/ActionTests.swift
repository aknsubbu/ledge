import Foundation
import Testing
@testable import LedgeProto

struct ActionTests {
    typealias Check = (String, Data) -> Void
    struct Entry {
        let req: Check, res: Check
        let decodeReq: (Data) throws -> Void, decodeRes: (Data) throws -> Void
    }

    static func a<P: Codable, R: Codable & Sendable>(_ p: P.Type, _ r: R.Type) -> Entry {
        Entry(req: { path, d in FixtureRoundTripTests.roundTrip(P.self, path, d) },
              res: { path, d in FixtureRoundTripTests.roundTrip(ActionSuccess<R>.self, path, d) },
              decodeReq: { _ = try JSONDecoder().decode(P.self, from: $0) },
              decodeRes: { _ = try JSONDecoder().decode(ActionSuccess<R>.self, from: $0) })
    }
    static func a<P: Codable>(_ p: P.Type) -> Entry { a(p, EmptyResult.self) }

    static let table: [String: Entry] = [
        "claude.decide": a(ClaudeDecideParams.self),
        "claude.inject": a(ClaudeInjectParams.self, ClaudeInjectResult.self),
        "claude.injectImage": a(ClaudeInjectImageParams.self, ClaudeInjectResult.self),
        "claude.interrupt": a(ClaudeInterruptParams.self),
        "claude.focusTerminal": a(ClaudeFocusTerminalParams.self),
        "claude.newSession": a(ClaudeNewSessionParams.self, ClaudeNewSessionResult.self),
        "claude.install.preview": a(ClaudeInstallPreviewParams.self, InstallPlan.self),
        "claude.install.apply": a(ClaudeInstallApplyParams.self, ClaudeInstallApplyResult.self),
        "claude.install.uninstall": a(ClaudeInstallUninstallParams.self),
        "proc.terminate": a(ProcTerminateParams.self),
        "server.open": a(ServerOpenParams.self), "server.stop": a(ServerStopParams.self),
        "server.restart": a(ServerRestartParams.self),
        "server.logs": a(ServerLogsParams.self, ServerLogsResult.self),
        "repo.open": a(RepoOpenParams.self), "repo.push": a(RepoPushParams.self, RepoPushResult.self),
        "calendar.join": a(CalendarJoinParams.self), "reminders.toggle": a(RemindersToggleParams.self),
        "media.command": a(MediaCommandParams.self),
        "audio.setVolume": a(AudioSetVolumeParams.self), "audio.setMuted": a(AudioSetMutedParams.self),
        "audio.setInputMuted": a(AudioSetInputMutedParams.self), "audio.setOutput": a(AudioSetOutputParams.self),
        "display.setBrightness": a(DisplaySetBrightnessParams.self), "display.sleep": a(DisplaySleepParams.self),
        "power.keepAwake": a(PowerKeepAwakeParams.self), "power.lock": a(PowerLockParams.self),
        "power.sleep": a(PowerSleepParams.self),
        "focus.set": a(FocusSetParams.self),
        "windows.snap": a(WindowsSnapParams.self),
        "app.launch": a(AppLaunchParams.self),
        "capture.screen": a(CaptureScreenParams.self, CaptureScreenResult.self),
        "capture.ocr": a(CaptureOcrParams.self, CaptureOcrResult.self),
        "dictate.start": a(DictateStartParams.self),
        "dictate.stop": a(DictateStopParams.self, DictateStopResult.self),
        "note.set": a(NoteSetParams.self),
        "timer.start": a(TimerStartParams.self), "timer.pause": a(TimerPauseParams.self),
        "timer.reset": a(TimerResetParams.self),
        "lan.pairing.start": a(LanPairingStartParams.self, LanPairingStartResult.self),
        "lan.pairing.cancel": a(LanPairingCancelParams.self),
        "lan.device.revoke": a(LanDeviceRevokeParams.self), "lan.device.rename": a(LanDeviceRenameParams.self),
        "lan.https.enable": a(LanHttpsEnableParams.self), "lan.https.disable": a(LanHttpsDisableParams.self),
        "lan.https.share": a(LanHttpsShareParams.self),
        "clipboard.copy": a(ClipboardCopyParams.self),
        "clipboard.copyImage": a(ClipboardCopyImageParams.self),
        "canvas.save": a(CanvasSaveParams.self, CanvasSaveResult.self),
        "mode.apply": a(ModeApplyParams.self, ModeApplyResult.self),
        "modes.setActive": a(ModesSetActiveParams.self),
        "layout.set": a(LayoutSetParams.self), "settings.set": a(SettingsSetParams.self),
        "permissions.request": a(PermissionsRequestParams.self),
        "permissions.openSettings": a(PermissionsOpenSettingsParams.self),
    ]

    @Test func testTableCoversEveryContractAction() {
        #expect(Self.table.count == 55)
    }

    @Test func testEveryActionFixtureRoundTrips() throws {
        let files = try FixtureLoader.files("actions")
        var seen = Set<String>()
        for (path, data) in files {
            let file = (path as NSString).lastPathComponent                    // claude.decide.request.json
            let stem = String(file.dropLast(".json".count))
            let isReq = stem.hasSuffix(".request")
            guard isReq || stem.hasSuffix(".response") else { Issue.record("bad name \(path)"); continue }
            let name = String(stem.dropLast(isReq ? ".request".count : ".response".count))
            guard let entry = Self.table[name] else { Issue.record("no action \(name)"); continue }
            (isReq ? entry.req : entry.res)(path, data)
            seen.insert(stem)
        }
        let expected = Set(Self.table.keys.flatMap { [$0 + ".request", $0 + ".response"] })
        #expect(seen == expected)
    }

    @Test func testFailureEnvelopeAndErrorCodes() throws {
        let src = #"{"ok":false,"error":{"code":"invalidState","message":"Approval is not pending"}}"#
        let f = try JSONDecoder().decode(ActionFailure.self, from: Data(src.utf8))
        #expect(f.error.code == .invalidState)
        #expect(try canonicalJSON(JSONEncoder().encode(f)) == canonicalJSON(Data(src.utf8)))
        for c in ["notFound", "invalidState", "denied", "unavailable", "unsupported", "badRequest", "internal"] {
            #expect(ActionErrorCode(rawValue: c) != nil)
        }
    }

    @Test func testSuccessEnvelopeRejectsOkFalse() {
        #expect(throws: (any Error).self) {
            _ = try JSONDecoder().decode(ActionSuccess<EmptyResult>.self, from: Data(#"{"ok":false}"#.utf8))
        }
    }

    @Test func testNegativeActionFixturesAreRejected() throws {
        let files = try FixtureLoader.negativeFiles("actions")
        #expect(files.count >= 15)
        for (path, data) in files {
            let file = (path as NSString).lastPathComponent
            guard let m = file.range(of: #"\.(request|response)\."#, options: .regularExpression) else { Issue.record("bad name \(path)"); continue }
            let name = String(file[..<m.lowerBound])
            let isReq = file[m].contains("request")
            guard let entry = Self.table[name] else { Issue.record("no action \(name)"); continue }
            let decode = isReq ? entry.decodeReq : entry.decodeRes
            // claude.inject.request.multiline is a schema-level rule (no CR/LF); Swift does not enforce string patterns.
            if file.contains("multiline") { continue }
            #expect(throws: (any Error).self, "\(path) must be rejected") { try decode(data) }
        }
    }

    @Test func testSuccessWithNoResultEncodesWithoutDataKey() throws {
        let out = try JSONEncoder().encode(ActionSuccess<EmptyResult>())
        #expect(try canonicalJSON(out) == #"{"ok":true}"#)
        #expect(throws: (any Error).self) {
            _ = try JSONDecoder().decode(ActionSuccess<EmptyResult>.self, from: Data(#"{"ok":true,"data":{}}"#.utf8))
        }
    }

    @Test func testResultBearingSuccessRequiresData() throws {
        #expect(throws: (any Error).self) {
            _ = try JSONDecoder().decode(ActionSuccess<ClaudeInjectResult>.self, from: Data(#"{"ok":true}"#.utf8))
        }
        #expect(throws: (any Error).self) { _ = try JSONEncoder().encode(ActionSuccess<ClaudeInjectResult>()) }
        // claude.newSession is the one action whose data may be absent.
        let r = try JSONDecoder().decode(ActionSuccess<ClaudeNewSessionResult>.self, from: Data(#"{"ok":true}"#.utf8))
        #expect(r.data == nil)
    }

    @Test func testSettingsSetRequiresLanScanRootsRepoOpener() throws {
        let full = try JSONEncoder().encode(SettingsSlice.defaults)
        _ = try JSONDecoder().decode(SettingsSetParams.self, from: full)
        for key in ["lan", "scanRoots", "repoOpener"] {
            var obj = try #require(try JSONSerialization.jsonObject(with: full) as? [String: Any])
            obj.removeValue(forKey: key)
            let data = try JSONSerialization.data(withJSONObject: obj)
            #expect(throws: (any Error).self, "missing \(key)") { try JSONDecoder().decode(SettingsSetParams.self, from: data) }
            // the slice itself stays lenient (LAN redaction)
            _ = try JSONDecoder().decode(SettingsSlice.self, from: data)
        }
    }
}

import Foundation
import Testing
@testable import LedgeProto

struct SettingsDefaultsTests {
    @Test func testDefaultsMatchIndexSection37() {
        let s = SettingsSlice.defaults
        #expect(s.version == 1)
        #expect(s.approvalTimeoutSec == 50)
        #expect(s.onApprovalTimeout == .fallthrough)
        #expect(s.units == .f)
        #expect(s.scanRoots == ["~/Dev"])
        #expect(s.repoOpener == ["code", "{path}"])
        #expect(s.hotkey == "alt+space")
        #expect(s.ui.mode == .window)
        #expect(s.lan.port == 47822)
        #expect(s.lan.blockedActions.isEmpty)
        #expect(s.lan.hostnames.isEmpty)
        #expect(s.dock.isEmpty && s.pinnedServers.isEmpty && s.promptTemplates.isEmpty)
        #expect(s.city == nil && s.countdown == nil)
    }

    @Test func testDefaultsEncodeAndRedecode() throws {
        let data = try JSONEncoder().encode(SettingsSlice.defaults)
        let back = try JSONDecoder().decode(SettingsSlice.self, from: data)
        #expect(back == SettingsSlice.defaults)
    }

    @Test func testRedactedLanViewDecodesLeniently() throws {
        // LAN clients get settings without scanRoots/repoOpener/lan (index §3.8); decoding must not throw.
        let src = #"{"version":1,"approvalTimeoutSec":50,"onApprovalTimeout":"fallthrough","units":"F","pinnedServers":[],"focus":{},"dock":[],"display":{},"hotkey":"alt+space","promptTemplates":[],"hideDockIcon":false,"launchAtLogin":false,"notifications":true,"ui":{"mode":"both"}}"#
        let s = try JSONDecoder().decode(SettingsSlice.self, from: Data(src.utf8))
        #expect(s.ui.mode == .both)
        #expect(s.scanRoots == SettingsSlice.defaults.scanRoots)
    }
}

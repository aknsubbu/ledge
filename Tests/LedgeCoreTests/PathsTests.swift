import Foundation
import Testing
@testable import LedgeCore

@Suite struct PathsTests {
    @Test func testLedgeHomeOverridesBothRoots() {
        let p = Paths.fromEnvironment(["LEDGE_HOME": "/tmp/lg-x"])
        #expect(p.appSupport.path == "/tmp/lg-x")
        #expect(p.dotLedge.path == "/tmp/lg-x/dot")
        #expect(p.run.path == "/tmp/lg-x/run")
        #expect(p.ingestSocket.path == "/tmp/lg-x/run/ingest.sock")
        #expect(p.lockFile.path == "/tmp/lg-x/run/ledge.lock")
        #expect(p.tokenFile.path == "/tmp/lg-x/token")
        #expect(p.binDir.path == "/tmp/lg-x/dot/bin")
        #expect(p.originalStatusline.path == "/tmp/lg-x/dot/original-statusline.json")
        #expect(p.captures.path == "/tmp/lg-x/dot/captures")
        #expect(p.canvas.path == "/tmp/lg-x/dot/canvas")
    }

    @Test func testDefaultsAreTheRealLocationsAndDotPathsHaveNoSpaces() {
        let p = Paths.default()
        #expect(p.appSupport.path.hasSuffix("/Library/Application Support/Ledge"))
        #expect(p.dotLedge.path.hasSuffix("/.ledge"))
        for url in [p.binDir, p.originalStatusline, p.captures, p.canvas] {
            #expect(!url.path.contains(" "))
        }
        // Unset LEDGE_HOME falls back to the defaults.
        #expect(Paths.fromEnvironment([:]) == p)
    }
}

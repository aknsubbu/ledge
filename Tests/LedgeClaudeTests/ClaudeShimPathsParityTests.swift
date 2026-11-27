import Foundation
import Testing
import LedgeCore
import LedgeShimCore

/// The shims mirror `Paths` by hand (they depend on LedgeProto only); both must resolve the same files.
@Suite struct ShimPathsParityTests {
    @Test func testLedgeHomeResolvesSameSocketAndOriginalStatusline() {
        let env = ["LEDGE_HOME": "/tmp/lg-parity", "HOME": "/Users/nobody"]
        let paths = Paths.fromEnvironment(env)
        #expect(ShimPaths.ingestSocket(env: ShimEnv(env)) == paths.ingestSocket.path)
        #expect(ShimPaths.originalStatusline(env: ShimEnv(env)) == paths.originalStatusline.path)
    }
    @Test func testDefaultHomeResolvesSameFiles() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let env = ["HOME": home]
        let paths = Paths.default()
        #expect(ShimPaths.ingestSocket(env: ShimEnv(env)) == paths.ingestSocket.path)
        #expect(ShimPaths.originalStatusline(env: ShimEnv(env)) == paths.originalStatusline.path)
    }
}

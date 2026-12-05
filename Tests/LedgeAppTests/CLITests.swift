import Foundation
import LedgeCore
import Testing
@testable import LedgeApp

@Test func printPathsUsesOverriddenRoot() throws {
    let paths = Paths.fromEnvironment(["LEDGE_HOME": "/tmp/ledge-print-paths-test"])
    let data = try CLI.printPaths(paths)
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
    #expect(json == [
        "appSupport": "/tmp/ledge-print-paths-test",
        "run": "/tmp/ledge-print-paths-test/run",
        "ingestSocket": "/tmp/ledge-print-paths-test/run/ingest.sock",
        "tokenFile": "/tmp/ledge-print-paths-test/token",
        "binDir": "/tmp/ledge-print-paths-test/dot/bin",
    ])
}

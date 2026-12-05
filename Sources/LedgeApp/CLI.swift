import Foundation
import LedgeCore

enum CLI {
    private struct PathOutput: Encodable {
        var appSupport: String
        var run: String
        var ingestSocket: String
        var tokenFile: String
        var binDir: String
    }

    static func printPaths(_ paths: Paths) throws -> Data {
        try JSONEncoder().encode(PathOutput(
            appSupport: paths.appSupport.path,
            run: paths.run.path,
            ingestSocket: paths.ingestSocket.path,
            tokenFile: paths.tokenFile.path,
            binDir: paths.binDir.path
        ))
    }

    static func run(arguments: [String], paths: Paths) throws -> Bool {
        guard arguments == ["--print-paths"] else { return false }
        FileHandle.standardOutput.write(try printPaths(paths))
        FileHandle.standardOutput.write(Data([0x0a]))
        return true
    }
}

import Foundation
import LedgeCore
import LedgeProto

public actor AgentUsagePoller {
    private struct Entry {
        let reader: any AgentUsageReading
        var latest: AgentUsage
    }

    private var entries: [Entry]
    private let clock: LedgeClock

    public init(readers: [any AgentUsageReading], clock: LedgeClock = SystemClock()) {
        self.entries = readers.map { Entry(reader: $0, latest: AgentUsage(agent: $0.agent, windows: [], asOf: nil)) }
        self.clock = clock
    }

    func current() -> [AgentUsage] {
        entries.map(\.latest)
    }

    public func poll() async -> [AgentUsage] {
        let readers = entries.map(\.reader)
        let clock = self.clock
        let results = await withTaskGroup(of: (Int, [AgentUsageWindow]?, Int).self) { group in
            for (index, reader) in readers.enumerated() {
                group.addTask {
                    do {
                        let windows = try await reader.read()
                        let asOf = Int(clock.now().timeIntervalSince1970)
                        return (index, windows, asOf)
                    } catch {
                        return (index, nil, 0)
                    }
                }
            }
            var collected: [(Int, [AgentUsageWindow]?, Int)] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }
        for (index, windows, asOf) in results {
            if let windows, !windows.isEmpty {
                entries[index].latest = AgentUsage(agent: entries[index].reader.agent, windows: windows, asOf: asOf)
            }
        }
        return entries.map(\.latest)
    }

    public static func installedReaders(
        env: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [any AgentUsageReading] {
        var readers: [any AgentUsageReading] = []
        if let exe = findExecutable(envVar: "LEDGE_CODEX_BIN", binaryName: "codex", env: env, home: home) {
            readers.append(CodexUsage(executable: exe))
        }
        if let exe = findExecutable(envVar: "LEDGE_AGY_BIN", binaryName: "agy", env: env, home: home) {
            readers.append(AntigravityUsage(executable: exe))
        }
        if let exe = findExecutable(envVar: "LEDGE_COPILOT_BIN", binaryName: "copilot", env: env, home: home) {
            readers.append(CopilotUsage(executable: exe))
        }
        if let exe = findExecutable(envVar: "LEDGE_GROK_BIN", binaryName: "grok", env: env, home: home) {
            readers.append(GrokUsage(executable: exe))
        }
        return readers
    }

    private static func findExecutable(
        envVar: String,
        binaryName: String,
        env: [String: String],
        home: URL
    ) -> String? {
        let fm = FileManager.default
        if let override = env[envVar], !override.isEmpty {
            return fm.isExecutableFile(atPath: override) ? override : nil
        }
        let candidates = [
            home.appendingPathComponent(".local/bin/\(binaryName)").path,
            "/opt/homebrew/bin/\(binaryName)",
            "/usr/local/bin/\(binaryName)",
        ]
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }
}

import Foundation
import LedgeProto

public struct AntigravityUsage: AgentUsageReading {
    public let agent: AgentKind = .antigravity
    public let executable: String
    public let timeout: TimeInterval

    public init(executable: String, timeout: TimeInterval = 25) {
        self.executable = executable
        self.timeout = timeout
    }

    public func read() async throws -> [AgentUsageWindow] {
        let versionOutput = try await AgentStdioSession.run(
            executable: executable,
            arguments: ["--version"],
            timeout: timeout
        ) { session in
            await collectStdout(from: session)
        }
        guard Self.isSupportedVersion(String(decoding: versionOutput, as: UTF8.self)) else {
            throw AgentUsageError.unsupportedVersion
        }

        let usageOutput = try await AgentStdioSession.run(
            executable: executable,
            arguments: ["-p", "/usage", "--output-format", "json"],
            timeout: timeout
        ) { session in
            let data = await collectStdout(from: session)
            if data.isEmpty {
                throw session.failureDetail("agy exited without output")
            }
            return data
        }
        return try Self.parse(usageOutput)
    }

    public static func parse(_ output: Data) throws -> [AgentUsageWindow] {
        let root: JSONValue
        do {
            root = try JSONDecoder().decode(JSONValue.self, from: output)
        } catch {
            throw AgentUsageError.failed("invalid JSON from Antigravity: \(error.localizedDescription)")
        }
        guard let groups = root["command"]?["data"]?["groups"]?.arrayValue else {
            throw AgentUsageError.failed("missing command.data.groups in Antigravity response")
        }

        let multiGroup = groups.count > 1
        var windows: [AgentUsageWindow] = []
        for group in groups {
            let groupName = group["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let buckets = group["buckets"]?.arrayValue else { continue }
            var groupWindows: [(rank: Int, window: AgentUsageWindow)] = []
            for bucket in buckets {
                guard let rawWindow = bucket["window"]?.stringValue, !rawWindow.isEmpty,
                      let remaining = bucket["remaining_fraction"]?.doubleValue,
                      let used = clampUsedPct((1 - remaining) * 100) else {
                    continue
                }
                let (baseLabel, rank): (String, Int) = switch rawWindow {
                case "5h": ("5-hour", 0)
                case "weekly": ("Weekly", 1)
                default: (rawWindow, 2)
                }
                let label = if multiGroup, let groupName, !groupName.isEmpty {
                    "\(groupName) \(baseLabel)"
                } else {
                    baseLabel
                }
                let resetsAt = bucket["reset_time"]?.stringValue.flatMap(parseAgentISO8601)
                groupWindows.append((rank, AgentUsageWindow(label: label, usedPct: used, resetsAt: resetsAt)))
            }
            groupWindows.sort { $0.rank < $1.rank }
            windows.append(contentsOf: groupWindows.map(\.window))
        }
        return windows
    }

    private static let versionRegex = try! NSRegularExpression(pattern: #"(\d+)\.(\d+)(?:\.(\d+))?"#)

    static func isSupportedVersion(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = versionRegex.firstMatch(in: text, range: range),
              let majRange = Range(match.range(at: 1), in: text),
              let minRange = Range(match.range(at: 2), in: text),
              let major = Int(text[majRange]),
              let minor = Int(text[minRange]) else {
            return false
        }
        let patch: Int
        if let patRange = Range(match.range(at: 3), in: text) {
            patch = Int(text[patRange]) ?? 0
        } else {
            patch = 0
        }
        return (major, minor, patch) >= (1, 1, 11)
    }
}

func collectStdout(from session: AgentStdioSession) async -> Data {
    var data = Data()
    for await chunk in session.chunks {
        data.append(chunk)
    }
    return data
}

func parseAgentISO8601(_ text: String) -> Int? {
    let withFrac = ISO8601DateFormatter()
    withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = withFrac.date(from: text) { return Int(date.timeIntervalSince1970) }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    return plain.date(from: text).map { Int($0.timeIntervalSince1970) }
}

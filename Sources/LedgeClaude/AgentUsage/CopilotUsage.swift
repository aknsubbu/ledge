import Foundation
import LedgeProto

public struct CopilotUsage: AgentUsageReading {
    public let agent: AgentKind = .copilot
    public let executable: String
    public let timeout: TimeInterval

    public init(executable: String, timeout: TimeInterval = 25) {
        self.executable = executable
        self.timeout = timeout
    }

    public func read() async throws -> [AgentUsageWindow] {
        try await AgentStdioSession.run(
            executable: executable,
            arguments: ["--headless", "--stdio", "--no-auto-update"],
            timeout: timeout
        ) { session in
            let body = Data(#"{"jsonrpc":"2.0","id":1,"method":"account.getQuota","params":{}}"#.utf8)
            let frame = Data("Content-Length: \(body.count)\r\n\r\n".utf8) + body
            try session.write(frame)

            var reader = ContentLengthJSONReader()
            var iterator = session.chunks.makeAsyncIterator()

            while true {
                while let message = try reader.popMessage() {
                    if message["id"]?.intValue == 1 {
                        if let error = message["error"], !error.isNull {
                            throw AgentUsageError.failed(formatRPCError(error))
                        }
                        guard let result = message["result"] else {
                            throw AgentUsageError.failed("missing result in Copilot response")
                        }
                        return try Self.parse(result)
                    }
                }
                guard let chunk = await iterator.next() else {
                    throw session.failureDetail("copilot server exited before replying")
                }
                reader.append(chunk)
            }
        }
    }

    public static func parse(_ result: JSONValue) throws -> [AgentUsageWindow] {
        guard let snapshots = result["quotaSnapshots"]?.objectValue else {
            throw AgentUsageError.failed("missing quotaSnapshots in Copilot response")
        }
        guard let premium = snapshots["premium_interactions"], !premium.isNull,
              let remaining = premium["remainingPercentage"]?.doubleValue,
              let used = clampUsedPct(100 - remaining) else {
            return []
        }
        let resetsAt = premium["resetDate"]?.stringValue.flatMap(parseISO8601)
        return [AgentUsageWindow(label: "Monthly", usedPct: used, resetsAt: resetsAt)]
    }

    private static func parseISO8601(_ text: String) -> Int? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFrac.date(from: text) { return Int(date.timeIntervalSince1970) }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text).map { Int($0.timeIntervalSince1970) }
    }
}

private struct ContentLengthJSONReader {
    private static let separator = Data([0x0D, 0x0A, 0x0D, 0x0A])
    private static let crlf = Data([0x0D, 0x0A])
    private var buffer = Data()
    private let decoder = JSONDecoder()

    mutating func append(_ chunk: Data) {
        buffer.append(chunk)
    }

    mutating func popMessage() throws -> JSONValue? {
        guard let sepRange = buffer.range(of: Self.separator) else { return nil }
        let headerData = buffer[buffer.startIndex ..< sepRange.lowerBound]
        var contentLength: Int?
        var cursor = headerData.startIndex
        while cursor < headerData.endIndex {
            let lineEnd = headerData.range(of: Self.crlf, in: cursor ..< headerData.endIndex)?.lowerBound ?? headerData.endIndex
            let lineData = headerData[cursor ..< lineEnd]
            cursor = lineEnd < headerData.endIndex ? headerData.index(lineEnd, offsetBy: Self.crlf.count) : headerData.endIndex
            guard !lineData.isEmpty else { continue }
            guard let line = String(data: lineData, encoding: .utf8) else {
                throw AgentUsageError.failed("invalid Content-Length header encoding")
            }
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                contentLength = Int(parts[1].trimmingCharacters(in: .whitespaces))
            }
        }
        guard let length = contentLength, length >= 0 else {
            throw AgentUsageError.failed("missing or invalid Content-Length header")
        }
        let bodyStart = sepRange.upperBound
        guard let bodyEnd = buffer.index(bodyStart, offsetBy: length, limitedBy: buffer.endIndex) else {
            return nil
        }
        let bodyData = Data(buffer[bodyStart ..< bodyEnd])
        buffer = Data(buffer[bodyEnd...])
        do {
            return try decoder.decode(JSONValue.self, from: bodyData)
        } catch {
            throw AgentUsageError.failed("invalid JSON-RPC body: \(error.localizedDescription)")
        }
    }
}

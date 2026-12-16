import Foundation
import LedgeProto

public struct CodexUsage: AgentUsageReading {
    public let agent: AgentKind = .codex
    public let executable: String
    public let timeout: TimeInterval

    public init(executable: String, timeout: TimeInterval = 25) {
        self.executable = executable
        self.timeout = timeout
    }

    public func read() async throws -> [AgentUsageWindow] {
        try await AgentStdioSession.run(executable: executable, arguments: ["app-server"], timeout: timeout) { session in
            let initReq = Data(#"{"method":"initialize","id":1,"params":{"clientInfo":{"name":"ledge","version":"1"}}}"#.utf8) + Data([0x0A])
            try session.write(initReq)

            var reader = LineJSONReader()
            var iterator = session.chunks.makeAsyncIterator()

            _ = try await nextResponse(id: 1, reader: &reader, iterator: &iterator, session: session)

            let followUp = Data(#"{"method":"initialized"}"#.utf8) + Data([0x0A])
                + Data(#"{"method":"account/rateLimits/read","id":2}"#.utf8) + Data([0x0A])
            try session.write(followUp)

            let response = try await nextResponse(id: 2, reader: &reader, iterator: &iterator, session: session)
            guard let result = response["result"] else {
                throw AgentUsageError.failed("missing result in Codex response")
            }
            return try Self.parse(result)
        }
    }

    private func nextResponse(
        id targetID: Int,
        reader: inout LineJSONReader,
        iterator: inout AsyncStream<Data>.AsyncIterator,
        session: AgentStdioSession
    ) async throws -> JSONValue {
        while true {
            while let message = reader.popMessage() {
                if message["id"]?.intValue == targetID {
                    if let error = message["error"], !error.isNull {
                        throw AgentUsageError.failed(formatRPCError(error))
                    }
                    return message
                }
            }
            guard let chunk = await iterator.next() else {
                throw session.failureDetail("codex app-server exited before replying to id \(targetID)")
            }
            reader.append(chunk)
        }
    }

    public static func parse(_ result: JSONValue) throws -> [AgentUsageWindow] {
        guard let limits = result["rateLimits"]?.objectValue else {
            throw AgentUsageError.failed("missing rateLimits in Codex response")
        }
        var windows: [AgentUsageWindow] = []
        for key in ["primary", "secondary"] {
            guard let raw = limits[key], !raw.isNull, let window = parseWindow(raw) else { continue }
            windows.append(window)
        }
        return windows
    }

    private static func parseWindow(_ value: JSONValue) -> AgentUsageWindow? {
        guard let rawUsed = value["usedPercent"]?.doubleValue,
              let used = clampUsedPct(rawUsed),
              let mins = value["windowDurationMins"]?.intValue,
              let label = windowLabel(mins: mins) else {
            return nil
        }
        return AgentUsageWindow(label: label, usedPct: used, resetsAt: value["resetsAt"]?.intValue)
    }

    private static func windowLabel(mins: Int) -> String? {
        switch mins {
        case 300: return "5-hour"
        case 10080: return "Weekly"
        case let m where m > 0 && m % 60 == 0: return "\(m / 60)-hour"
        case let m where m > 0: return "\(m)-min"
        default: return nil
        }
    }
}

private struct LineJSONReader {
    private var buffer = Data()
    private let decoder = JSONDecoder()

    mutating func append(_ chunk: Data) {
        buffer.append(chunk)
    }

    mutating func popMessage() -> JSONValue? {
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            var lineData = Data(buffer[buffer.startIndex ..< newlineIndex])
            buffer = Data(buffer[buffer.index(after: newlineIndex)...])
            if lineData.last == 0x0D { lineData.removeLast() }
            guard !lineData.isEmpty else { continue }
            if let value = try? decoder.decode(JSONValue.self, from: lineData), value.objectValue != nil {
                return value
            }
        }
        return nil
    }
}

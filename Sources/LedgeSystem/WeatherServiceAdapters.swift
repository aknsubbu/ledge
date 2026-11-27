import Foundation
import LedgeCore

/// Minimal GET seam so the weather service can be tested without the network.
public protocol HTTPFetching: Sendable {
    func get(_ url: URL, timeout: Duration) async throws -> (Data, Int)
}

/// Real fetcher over `URLSession`. Returns the body and HTTP status.
public struct URLSessionHTTPFetcher: HTTPFetching {
    public init() {}

    public func get(_ url: URL, timeout: Duration) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        let parts = timeout.components
        request.timeoutInterval = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

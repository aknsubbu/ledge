import Foundation
import LedgeCore
import LedgeProto
@testable import LedgeSystem

/// Scripted HTTP fetcher: each `get` consumes the next reply; running out of replies is a failure.
actor FakeHTTPFetcher: HTTPFetching {
    enum Reply: Sendable { case ok(Data, Int), fail }
    private var replies: [Reply]
    private(set) var requested: [URL] = []

    init(_ replies: [Reply]) { self.replies = replies }

    func get(_ url: URL, timeout: Duration) async throws -> (Data, Int) {
        requested.append(url)
        guard !replies.isEmpty else { throw URLError(.notConnectedToInternet) }
        switch replies.removeFirst() {
        case .ok(let data, let status): return (data, status)
        case .fail: throw URLError(.timedOut)
        }
    }
}

enum WeatherFixtures {
    static let overcast = Data(#"{"latitude":37.78,"longitude":-122.42,"current":{"time":"2026-11-26T14:00","interval":900,"temperature_2m":14.3,"weather_code":3}}"#.utf8)
    /// Three hours (the middle temperature is null) and two days (only one has a low).
    static let forecast = Data(#"""
    {"utc_offset_seconds":-18000,
     "current":{"time":1000,"temperature_2m":10.0,"weather_code":0,"is_day":1},
     "hourly":{"time":[1000,4600,8200],"temperature_2m":[10.0,null,12.0],"weather_code":[0,1,2],"is_day":[1,1,0]},
     "daily":{"time":[0,86400],"weather_code":[3,61],"temperature_2m_max":[15.0,16.0],"temperature_2m_min":[5.0],
              "sunrise":[100,86500],"sunset":[200,86600]}}
    """#.utf8)
    static let nullTemperature = Data(#"{"current":{"temperature_2m":null,"weather_code":3}}"#.utf8)
    static let missingTemperature = Data(#"{"current":{"weather_code":3}}"#.utf8)
}

let sanFrancisco = SettingsCity(label: "San Francisco", lat: 37.7749, lon: -122.4194)

func makeWeatherHub(clock: LedgeClock) -> Hub {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ledge-weather-\(UUID().uuidString)")
    return Hub(paths: Paths(appSupport: dir, dotLedge: dir.appendingPathComponent("dot")), clock: clock)
}

func decodeWeather(_ env: AnySliceEnvelope?) throws -> WeatherSlice? {
    guard let data = env?.data else { return nil }
    return try JSONDecoder().decode(WeatherSlice.self, from: JSONEncoder().encode(data))
}

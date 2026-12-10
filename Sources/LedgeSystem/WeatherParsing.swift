import Foundation
import LedgeCore

/// Builds the only URL the weather service ever requests. Coordinates are always `en_US_POSIX` formatted.
public enum WeatherURL {
    public static func build(lat: Double, lon: Double) -> URL {
        let posix = Locale(identifier: "en_US_POSIX")
        let latText = String(format: "%.4f", locale: posix, lat)
        let lonText = String(format: "%.4f", locale: posix, lon)
        let query = [
            "latitude=\(latText)",
            "longitude=\(lonText)",
            "current=temperature_2m,weather_code,is_day",
            "hourly=temperature_2m,weather_code,is_day",
            "daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset",
            "timezone=auto",
            "timeformat=unixtime",
            "forecast_hours=12",
            "forecast_days=5",
        ].joined(separator: "&")
        // Force-unwrap is safe: the string is built from a fixed host and formatted numbers.
        return URL(string: "https://api.open-meteo.com/v1/forecast?\(query)")!
    }
}

/// One parsed Open-Meteo response. Forecast parts the response lacks are absent, never zero.
public struct WeatherReading: Sendable, Equatable {
    public struct Hour: Sendable, Equatable {
        public let time: Int
        public let tempC: Double
        public let code: Int
        public let isDay: Bool
    }

    public struct Day: Sendable, Equatable {
        public let day: Int
        public let hiC: Double
        public let loC: Double
        public let code: Int
    }

    public var tempC: Double
    public var code: Int
    public var isDay: Bool?
    public var hiC: Double?
    public var loC: Double?
    public var sunrise: Int?
    public var sunset: Int?
    public var utcOffsetSec: Int?
    public var hourly: [Hour] = []
    public var daily: [Day] = []
}

/// A missing or null current temperature or code is an error. The forecast sections are best effort:
/// a section that cannot be read is dropped, and so is any entry with a missing value.
public enum WeatherParser {
    static let maxHours = 12
    static let maxDays = 5

    /// Decodes to nil instead of failing the whole payload.
    private struct Lenient<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    private struct Payload: Decodable {
        struct Current: Decodable {
            let temperature: Double?
            let code: Int?
            let isDay: Lenient<Int>?

            enum CodingKeys: String, CodingKey {
                case temperature = "temperature_2m"
                case code = "weather_code"
                case isDay = "is_day"
            }
        }

        struct Hourly: Decodable {
            let time: [Int?]
            let temperature: [Double?]
            let code: [Int?]
            let isDay: [Int?]

            enum CodingKeys: String, CodingKey {
                case time
                case temperature = "temperature_2m"
                case code = "weather_code"
                case isDay = "is_day"
            }
        }

        struct Daily: Decodable {
            let time: [Int?]
            let code: [Int?]
            let high: [Double?]
            let low: [Double?]
            let sunrise: [Int?]?
            let sunset: [Int?]?

            enum CodingKeys: String, CodingKey {
                case time, sunrise, sunset
                case code = "weather_code"
                case high = "temperature_2m_max"
                case low = "temperature_2m_min"
            }
        }

        let current: Current?
        let utcOffset: Lenient<Int>?
        let hourly: Lenient<Hourly>?
        let daily: Lenient<Daily>?

        enum CodingKeys: String, CodingKey {
            case current, hourly, daily
            case utcOffset = "utc_offset_seconds"
        }
    }

    public static func parse(_ data: Data) throws -> WeatherReading {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            throw LedgeError(code: .unavailable, message: "unreadable weather response")
        }
        guard let current = payload.current, let temperature = current.temperature, let code = current.code else {
            throw LedgeError(code: .unavailable, message: "weather response has no temperature")
        }
        var reading = WeatherReading(tempC: temperature, code: code)
        reading.isDay = current.isDay?.value.map { $0 != 0 }
        reading.utcOffsetSec = payload.utcOffset?.value

        if let h = payload.hourly?.value {
            let count = min(h.time.count, h.temperature.count, h.code.count, h.isDay.count)
            reading.hourly = Array((0..<count).compactMap { i -> WeatherReading.Hour? in
                guard let time = h.time[i], let temp = h.temperature[i], let code = h.code[i], let isDay = h.isDay[i] else { return nil }
                return .init(time: time, tempC: temp, code: code, isDay: isDay != 0)
            }.prefix(maxHours))
        }

        if let d = payload.daily?.value {
            // Index 0 is today.
            reading.hiC = d.high.first.flatMap { $0 }
            reading.loC = d.low.first.flatMap { $0 }
            reading.sunrise = d.sunrise?.first.flatMap { $0 }
            reading.sunset = d.sunset?.first.flatMap { $0 }
            let count = min(d.time.count, d.code.count, d.high.count, d.low.count)
            reading.daily = Array((0..<count).compactMap { i -> WeatherReading.Day? in
                guard let day = d.time[i], let code = d.code[i], let high = d.high[i], let low = d.low[i] else { return nil }
                return .init(day: day, hiC: high, loC: low, code: code)
            }.prefix(maxDays))
        }
        return reading
    }
}

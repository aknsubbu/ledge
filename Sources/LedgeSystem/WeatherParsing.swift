import Foundation
import LedgeCore

/// Builds the only URL the weather service ever requests. Coordinates are always `en_US_POSIX` formatted.
public enum WeatherURL {
    public static func build(lat: Double, lon: Double) -> URL {
        let posix = Locale(identifier: "en_US_POSIX")
        let latText = String(format: "%.4f", locale: posix, lat)
        let lonText = String(format: "%.4f", locale: posix, lon)
        // Force-unwrap is safe: the string is built from a fixed host and formatted numbers.
        return URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(latText)&longitude=\(lonText)&current=temperature_2m,weather_code")!
    }
}

/// Parses an Open-Meteo `current` payload. A missing or null temperature or code is an error, never zero.
public enum WeatherParser {
    private struct Payload: Decodable {
        struct Current: Decodable {
            let temperature: Double?
            let code: Int?

            enum CodingKeys: String, CodingKey {
                case temperature = "temperature_2m"
                case code = "weather_code"
            }
        }
        let current: Current?
    }

    public static func parse(_ data: Data) throws -> (tempC: Double, code: Int) {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            throw LedgeError(code: .unavailable, message: "unreadable weather response")
        }
        guard let current = payload.current, let temperature = current.temperature, let code = current.code else {
            throw LedgeError(code: .unavailable, message: "weather response has no temperature")
        }
        return (temperature, code)
    }
}

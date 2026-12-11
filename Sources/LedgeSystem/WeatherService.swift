import Foundation
import LedgeCore
import LedgeProto

/// `weather` slice: current conditions and a short forecast for the city in Settings (Open-Meteo, no key).
/// The only host this service ever requests is `api.open-meteo.com` (see `WeatherURL`).
public actor WeatherService: LedgeService {
    public nonisolated let name = "weather"

    static let successInterval: Duration = .seconds(15 * 60)
    static let retryInterval: Duration = .seconds(2 * 60)
    static let requestTimeout: Duration = .seconds(10)
    static let staleMessage = "Weather unavailable — showing last update"
    static let failedMessage = "Weather unavailable"

    private let http: HTTPFetching
    private let clock: LedgeClock
    private var hub: Hub?
    private var city = SettingsCity.newYork
    private var requestGeneration = 0
    private var lastData: WeatherSlice?
    private var observer: Task<Void, Never>?
    private var polling: Task<Void, Never>?

    public init(http: HTTPFetching = URLSessionHTTPFetcher(), clock: LedgeClock = SystemClock()) {
        self.http = http
        self.clock = clock
    }

    public func start(hub: Hub) async {
        let changes = await hub.settingsChanges()
        await attach(hub: hub)
        startPolling()
        observer = Task {
            for await settings in changes {
                guard !Task.isCancelled else { return }
                await self.applyCity(settings.city)
            }
        }
    }

    private func startPolling() {
        polling?.cancel()
        polling = Task {
            while !Task.isCancelled {
                let delay = await self.refresh()
                try? await self.clock.sleep(for: delay)
            }
        }
    }

    public func stop() async {
        requestGeneration += 1
        observer?.cancel()
        polling?.cancel()
        observer = nil
        polling = nil
    }

    public func handle(action: String, params: Data) async throws -> Data? { nil }

    // MARK: internal (tests use these through @testable import)

    func attach(hub: Hub) async {
        self.hub = hub
        city = await hub.settings().city ?? .newYork
    }

    /// Stores a city from Settings; a change refetches immediately.
    func applyCity(_ saved: SettingsCity?) async {
        let next = saved ?? .newYork
        guard next != city else { return }
        lastData = nil
        city = next
        requestGeneration += 1
        if polling != nil {
            startPolling()
        } else {
            _ = await refresh()
        }
    }

    /// Fetches once and publishes. Returns how long to wait before the next attempt.
    @discardableResult
    func refresh() async -> Duration {
        requestGeneration += 1
        let generation = requestGeneration
        let requestedCity = city
        do {
            let url = WeatherURL.build(lat: requestedCity.lat, lon: requestedCity.lon)
            let (data, status) = try await http.get(url, timeout: Self.requestTimeout)
            guard generation == requestGeneration else { return Self.retryInterval }
            guard status == 200 else { throw LedgeError(code: .unavailable, message: "HTTP \(status)") }
            let slice = Self.slice(
                from: try WeatherParser.parse(data), city: requestedCity.label, fetchedAt: Int(clock.now().timeIntervalSince1970)
            )
            lastData = slice
            await hub?.publish(name, status: .ok, message: nil, data: slice)
            return Self.successInterval
        } catch {
            guard generation == requestGeneration else { return Self.retryInterval }
            let message = lastData == nil ? Self.failedMessage : Self.staleMessage
            await hub?.publish(name, status: .error, message: message, data: lastData)
            return Self.retryInterval
        }
    }

    private static func slice(from reading: WeatherReading, city: String, fetchedAt: Int) -> WeatherSlice {
        let hourly = reading.hourly.map {
            WeatherHour(time: $0.time, tempC: $0.tempC, tempF: fahrenheit($0.tempC), code: $0.code, isDay: $0.isDay)
        }
        let daily = reading.daily.map {
            WeatherDay(day: $0.day, hiC: $0.hiC, hiF: fahrenheit($0.hiC), loC: $0.loC, loF: fahrenheit($0.loC), code: $0.code)
        }
        return WeatherSlice(
            tempC: reading.tempC,
            tempF: fahrenheit(reading.tempC),
            condition: WeatherCodes.condition(for: reading.code),
            code: reading.code,
            city: city,
            fetchedAt: fetchedAt,
            hiC: reading.hiC,
            hiF: reading.hiC.map(fahrenheit),
            loC: reading.loC,
            loF: reading.loC.map(fahrenheit),
            isDay: reading.isDay,
            sunrise: reading.sunrise,
            sunset: reading.sunset,
            utcOffsetSec: reading.utcOffsetSec,
            hourly: hourly.isEmpty ? nil : hourly,
            daily: daily.isEmpty ? nil : daily
        )
    }

    private static func fahrenheit(_ celsius: Double) -> Double {
        ((celsius * 9 / 5 + 32) * 10).rounded() / 10
    }
}

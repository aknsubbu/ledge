import Foundation
import LedgeCore
import LedgeProto

/// `weather` slice: current temperature and condition for the city in Settings (Open-Meteo, no key).
/// The only host this service ever requests is `api.open-meteo.com` (see `WeatherURL`).
public actor WeatherService: LedgeService {
    public nonisolated let name = "weather"

    static let successInterval: Duration = .seconds(15 * 60)
    static let retryInterval: Duration = .seconds(2 * 60)
    static let requestTimeout: Duration = .seconds(10)
    static let noCityMessage = "Set a city in Settings"
    static let staleMessage = "Weather unavailable — showing last update"
    static let failedMessage = "Weather unavailable"

    private let http: HTTPFetching
    private let clock: LedgeClock
    private var hub: Hub?
    private var city: SettingsCity?
    private var lastData: WeatherSlice?
    private var tasks: [Task<Void, Never>] = []

    public init(http: HTTPFetching = URLSessionHTTPFetcher(), clock: LedgeClock = SystemClock()) {
        self.http = http
        self.clock = clock
    }

    public func start(hub: Hub) async {
        await attach(hub: hub)
        let changes = await hub.settingsChanges()
        let observer = Task {
            for await settings in changes {
                await self.applyCity(settings.city)
            }
        }
        let loop = Task {
            while !Task.isCancelled {
                let delay = await self.refresh()
                try? await self.clock.sleep(for: delay)
            }
        }
        tasks = [observer, loop]
    }

    public func stop() async {
        tasks.forEach { $0.cancel() }
        tasks = []
    }

    public func handle(action: String, params: Data) async throws -> Data? { nil }

    // MARK: internal (tests use these through @testable import)

    func attach(hub: Hub) async {
        self.hub = hub
        city = await hub.settings().city
    }

    /// Stores a city from Settings; a change refetches immediately.
    func applyCity(_ newCity: SettingsCity?) async {
        guard newCity != city else { return }
        city = newCity
        _ = await refresh()
    }

    /// Fetches once and publishes. Returns how long to wait before the next attempt.
    @discardableResult
    func refresh() async -> Duration {
        guard let city else {
            await hub?.publish(name, status: .unavailable, message: Self.noCityMessage, data: WeatherSlice?.none)
            return Self.successInterval
        }
        do {
            let url = WeatherURL.build(lat: city.lat, lon: city.lon)
            let (data, status) = try await http.get(url, timeout: Self.requestTimeout)
            guard status == 200 else { throw LedgeError(code: .unavailable, message: "HTTP \(status)") }
            let parsed = try WeatherParser.parse(data)
            let slice = WeatherSlice(
                tempC: parsed.tempC,
                tempF: Self.fahrenheit(parsed.tempC),
                condition: WeatherCodes.condition(for: parsed.code),
                code: parsed.code,
                city: city.label,
                fetchedAt: Int(clock.now().timeIntervalSince1970)
            )
            lastData = slice
            await hub?.publish(name, status: .ok, message: nil, data: slice)
            return Self.successInterval
        } catch {
            let message = lastData == nil ? Self.failedMessage : Self.staleMessage
            await hub?.publish(name, status: .error, message: message, data: lastData)
            return Self.retryInterval
        }
    }

    private static func fahrenheit(_ celsius: Double) -> Double {
        ((celsius * 9 / 5 + 32) * 10).rounded() / 10
    }
}

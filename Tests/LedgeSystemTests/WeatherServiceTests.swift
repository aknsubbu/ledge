import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeSystem

struct WeatherServiceTests {
    @Test func testURLBuilder() {
        let url = WeatherURL.build(lat: 37.7749, lon: -122.4194)
        #expect(url.absoluteString == "https://api.open-meteo.com/v1/forecast?latitude=37.7749&longitude=-122.4194&current=temperature_2m,weather_code,is_day&hourly=temperature_2m,weather_code,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset&timezone=auto&timeformat=unixtime&forecast_hours=12&forecast_days=5")
        #expect(url.host == "api.open-meteo.com")
    }

    @Test func testParseFixture() throws {
        let parsed = try WeatherParser.parse(WeatherFixtures.overcast)
        #expect(parsed.tempC == 14.3)
        #expect(parsed.code == 3)
    }

    @Test func testParsesForecastDroppingIncompleteEntries() throws {
        let reading = try WeatherParser.parse(WeatherFixtures.forecast)
        #expect(reading.hourly.map(\.time) == [1000, 8200])
        #expect(reading.hourly.last?.isDay == false)
        #expect(reading.daily.count == 1)
        #expect(reading.hiC == 15.0 && reading.loC == 5.0)
        #expect(reading.sunrise == 100 && reading.sunset == 200)
        #expect(reading.utcOffsetSec == -18000)
        #expect(reading.isDay == true)
    }

    @Test func testCurrentOnlyResponseHasNoForecast() throws {
        let reading = try WeatherParser.parse(WeatherFixtures.overcast)
        #expect(reading.hiC == nil && reading.loC == nil)
        #expect(reading.hourly.isEmpty && reading.daily.isEmpty)
    }

    @Test func testMalformedForecastKeepsCurrent() throws {
        let body = Data(#"{"current":{"temperature_2m":3,"weather_code":0},"hourly":"nope","daily":{"time":null}}"#.utf8)
        let reading = try WeatherParser.parse(body)
        #expect(reading.tempC == 3)
        #expect(reading.hourly.isEmpty && reading.daily.isEmpty)
    }

    @Test func testForecastIsCappedAtTwelveHoursAndFiveDays() throws {
        let hours = (0..<20).map(String.init).joined(separator: ",")
        let days = (0..<8).map(String.init).joined(separator: ",")
        let zeros20 = Array(repeating: "1", count: 20).joined(separator: ",")
        let zeros8 = Array(repeating: "1", count: 8).joined(separator: ",")
        let body = Data("""
        {"current":{"temperature_2m":1,"weather_code":0},
         "hourly":{"time":[\(hours)],"temperature_2m":[\(zeros20)],"weather_code":[\(zeros20)],"is_day":[\(zeros20)]},
         "daily":{"time":[\(days)],"weather_code":[\(zeros8)],"temperature_2m_max":[\(zeros8)],"temperature_2m_min":[\(zeros8)]}}
        """.utf8)
        let reading = try WeatherParser.parse(body)
        #expect(reading.hourly.count == 12)
        #expect(reading.daily.count == 5)
    }

    @Test func testServicePublishesForecastInBothUnits() async throws {
        let clock = ManualClock()
        let hub = makeWeatherHub(clock: clock)
        let fake = FakeHTTPFetcher([.ok(WeatherFixtures.forecast, 200), .ok(WeatherFixtures.overcast, 200)])
        let service = WeatherService(http: fake, clock: clock)
        await service.attach(hub: hub)
        await service.applyCity(sanFrancisco)
        let full = try decodeWeather(await hub.snapshot()["weather"])
        #expect(full?.hiF == 59.0)
        #expect(full?.loF == 41.0)
        #expect(full?.hourly?.first?.tempF == 50.0)
        #expect(full?.daily?.first?.hiF == 59.0)
        #expect(full?.utcOffsetSec == -18000)
        _ = await service.refresh()
        let bare = try decodeWeather(await hub.snapshot()["weather"])
        #expect(bare?.hiC == nil)
        #expect(bare?.hourly == nil)
        #expect(bare?.daily == nil)
    }

    @Test func testEveryMappedCode() {
        let table: [(Int, String)] = [
            (0, "Clear sky"), (1, "Mainly clear"), (2, "Partly cloudy"), (3, "Overcast"), (45, "Fog"), (48, "Rime fog"),
            (51, "Light drizzle"), (53, "Drizzle"), (55, "Dense drizzle"), (56, "Light freezing drizzle"),
            (57, "Freezing drizzle"), (61, "Light rain"), (63, "Rain"), (65, "Heavy rain"),
            (66, "Light freezing rain"), (67, "Freezing rain"), (71, "Light snow"), (73, "Snow"), (75, "Heavy snow"),
            (77, "Snow grains"), (80, "Light showers"), (81, "Showers"), (82, "Violent showers"),
            (85, "Light snow showers"), (86, "Snow showers"), (95, "Thunderstorm"), (96, "Thunderstorm, hail"),
            (99, "Severe thunderstorm, hail"),
        ]
        for (code, text) in table {
            #expect(WeatherCodes.condition(for: code) == text)
        }
        #expect(WeatherCodes.condition(for: 4) == "Unknown")
        #expect(WeatherCodes.condition(for: 100) == "Unknown")
    }

    @Test func testMissingOrNullTemperatureIsErrorNotZero() {
        #expect(throws: LedgeError.self) { try WeatherParser.parse(WeatherFixtures.nullTemperature) }
        #expect(throws: LedgeError.self) { try WeatherParser.parse(WeatherFixtures.missingTemperature) }
    }

    @Test func testNoCityShowsNewYork() async throws {
        let clock = ManualClock()
        let hub = makeWeatherHub(clock: clock)
        let fake = FakeHTTPFetcher([.ok(WeatherFixtures.overcast, 200)])
        let service = WeatherService(http: fake, clock: clock)
        await service.attach(hub: hub)
        _ = await service.refresh()
        let env = await hub.snapshot()["weather"]
        #expect(env?.status == .ok)
        #expect(try decodeWeather(env)?.city == "New York")
        let url = await fake.requested.first?.absoluteString ?? ""
        #expect(url.contains("latitude=40.7128") && url.contains("longitude=-74.0060"))
    }

    @Test func testSuccessPublishesConvertedSlice() async throws {
        let clock = ManualClock()
        let hub = makeWeatherHub(clock: clock)
        let fake = FakeHTTPFetcher([.ok(WeatherFixtures.overcast, 200)])
        let service = WeatherService(http: fake, clock: clock)
        await service.attach(hub: hub)
        await service.applyCity(sanFrancisco)
        let env = await hub.snapshot()["weather"]
        #expect(env?.status == .ok)
        let slice = try decodeWeather(env)
        #expect(slice?.tempC == 14.3)
        #expect(slice?.tempF == 57.7)
        #expect(slice?.condition == "Overcast")
        #expect(slice?.code == 3)
        #expect(slice?.city == "San Francisco")
        #expect(slice?.fetchedAt == 1_700_000_000)
        #expect(await fake.requested.allSatisfy { $0.host == "api.open-meteo.com" })
    }

    @Test func testOfflineKeepsLastDataWithErrorStatus() async throws {
        let clock = ManualClock()
        let hub = makeWeatherHub(clock: clock)
        let fake = FakeHTTPFetcher([.ok(WeatherFixtures.overcast, 200), .fail])
        let service = WeatherService(http: fake, clock: clock)
        await service.attach(hub: hub)
        await service.applyCity(sanFrancisco)
        _ = await service.refresh()
        let env = await hub.snapshot()["weather"]
        #expect(env?.status == .error)
        #expect(env?.message == "Weather unavailable — showing last update")
        #expect(try decodeWeather(env)?.tempC == 14.3)
    }

    @Test func testOfflineWithoutPriorDataHasNoData() async throws {
        let clock = ManualClock()
        let hub = makeWeatherHub(clock: clock)
        let fake = FakeHTTPFetcher([.fail])
        let service = WeatherService(http: fake, clock: clock)
        await service.attach(hub: hub)
        await service.applyCity(sanFrancisco)
        let env = await hub.snapshot()["weather"]
        #expect(env?.status == .error)
        #expect(env?.data == nil)
    }

    @Test func testRefreshEvery15MinOnSuccessAndRetryAfter2MinOnFailure() async {
        let clock = ManualClock()
        let hub = makeWeatherHub(clock: clock)
        let fake = FakeHTTPFetcher([.ok(WeatherFixtures.overcast, 200), .ok(WeatherFixtures.overcast, 200), .fail])
        let service = WeatherService(http: fake, clock: clock)
        await service.attach(hub: hub)
        await service.applyCity(sanFrancisco)
        let success = await service.refresh()
        #expect(success == .seconds(900))
        clock.advance(by: .seconds(900))
        let failure = await service.refresh()
        #expect(failure == .seconds(120))
    }

    @Test func testCityChangeRefetchesImmediately() async {
        let clock = ManualClock()
        let hub = makeWeatherHub(clock: clock)
        let fake = FakeHTTPFetcher([.ok(WeatherFixtures.overcast, 200), .ok(WeatherFixtures.overcast, 200)])
        let service = WeatherService(http: fake, clock: clock)
        await service.attach(hub: hub)
        // Still no saved city: the default is unchanged, so nothing is fetched.
        await service.applyCity(nil)
        #expect(await fake.requested.isEmpty)
        await service.applyCity(sanFrancisco)
        #expect(await fake.requested.count == 1)
        #expect(await hub.snapshot()["weather"]?.status == .ok)
    }

    @Test func testNon200IsError() async {
        let clock = ManualClock()
        let hub = makeWeatherHub(clock: clock)
        let fake = FakeHTTPFetcher([.ok(Data(), 500)])
        let service = WeatherService(http: fake, clock: clock)
        await service.attach(hub: hub)
        await service.applyCity(sanFrancisco)
        let env = await hub.snapshot()["weather"]
        #expect(env?.status == .error)
        #expect(env?.data == nil)
    }
}

private actor DelayedFirstForecast: HTTPFetching {
    private var pending: CheckedContinuation<(Data, Int), Never>?
    private let started: AsyncStream<Void>.Continuation
    init(started: AsyncStream<Void>.Continuation) { self.started = started }

    func get(_ url: URL, timeout: Duration) async throws -> (Data, Int) {
        if pending == nil {
            return await withCheckedContinuation {
                pending = $0
                started.yield(())
            }
        }
        return (WeatherFixtures.forecast, 200)
    }

    func finish(status: Int) {
        pending?.resume(returning: (WeatherFixtures.overcast, status))
        pending = nil
    }
}

extension WeatherServiceTests {
    @Test(arguments: [200, 503]) func oldCityResponseCannotReplaceNewCity(status: Int) async throws {
        let clock = ManualClock()
        let hub = makeWeatherHub(clock: clock)
        let (started, ready) = AsyncStream<Void>.makeStream()
        let http = DelayedFirstForecast(started: ready)
        let service = WeatherService(http: http, clock: clock)
        await service.attach(hub: hub)
        let first = Task { await service.refresh() }
        var iterator = started.makeAsyncIterator()
        _ = await iterator.next()
        await service.applyCity(sanFrancisco)
        let latest = await hub.snapshot()["weather"]
        #expect(try decodeWeather(latest)?.city == sanFrancisco.label)
        await http.finish(status: status)
        _ = await first.value
        #expect(await hub.snapshot()["weather"] == latest)
    }

    @Test func changingCityDropsTheOldCachedReadingOnFailure() async {
        let clock = ManualClock()
        let hub = makeWeatherHub(clock: clock)
        let http = FakeHTTPFetcher([.ok(WeatherFixtures.overcast, 200), .fail])
        let service = WeatherService(http: http, clock: clock)
        await service.attach(hub: hub)
        _ = await service.refresh()
        await service.applyCity(sanFrancisco)
        let latest = await hub.snapshot()["weather"]
        #expect(latest?.status == .error)
        #expect(latest?.data == nil)
    }
}

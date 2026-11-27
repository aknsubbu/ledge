import Foundation
import Testing
import LedgeCore
import LedgeProto
@testable import LedgeSystem

struct WeatherServiceTests {
    @Test func testURLBuilder() {
        let url = WeatherURL.build(lat: 37.7749, lon: -122.4194)
        #expect(url.absoluteString == "https://api.open-meteo.com/v1/forecast?latitude=37.7749&longitude=-122.4194&current=temperature_2m,weather_code")
        #expect(url.host == "api.open-meteo.com")
    }

    @Test func testParseFixture() throws {
        let parsed = try WeatherParser.parse(WeatherFixtures.overcast)
        #expect(parsed.tempC == 14.3)
        #expect(parsed.code == 3)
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

    @Test func testNoCityIsUnavailable() async throws {
        let clock = ManualClock()
        let hub = makeWeatherHub(clock: clock)
        let fake = FakeHTTPFetcher([])
        let service = WeatherService(http: fake, clock: clock)
        await service.attach(hub: hub)
        _ = await service.refresh()
        let env = await hub.snapshot()["weather"]
        #expect(env?.status == .unavailable)
        #expect(env?.message == "Set a city in Settings")
        #expect(await fake.requested.isEmpty)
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
        let fake = FakeHTTPFetcher([.ok(WeatherFixtures.overcast, 200)])
        let service = WeatherService(http: fake, clock: clock)
        await service.attach(hub: hub)
        _ = await service.refresh()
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

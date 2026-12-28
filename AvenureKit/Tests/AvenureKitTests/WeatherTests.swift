import Foundation
import Testing
@testable import AvenureKit

private let noon = Date(timeIntervalSince1970: 1_767_268_800 + 12 * 3_600)   // 2026-01-02 00:00 UTC

@Suite("Weather")
struct WeatherTests {
    static func reply(temp: Double = 14.2, code: Int = 2, hourly: Int = 24, mismatched: Bool = false) -> Data {
        let start = 1_767_268_800.0
        let hours = (0..<hourly).map { start + Double($0) * 3_600 }
        let temps = hours.map { _ in "12.5" }.joined(separator: ",")
        let codes = hours.map { _ in "3" }.joined(separator: ",")
        let precip = hours.map { _ in "10" }.joined(separator: ",")
        let days = [start, start + 86_400, start + 172_800]
        return Data("""
        {"latitude":51.52,"longitude":-0.12,"current":{"temperature_2m":\(temp),"apparent_temperature":12.0,"weather_code":\(code),
        "is_day":1,"wind_speed_10m":11.3,"relative_humidity_2m":71},
        "hourly":{"time":[\(hours.map { String(Int($0)) }.joined(separator: ","))],"temperature_2m":[\(temps)],"weather_code":[\(codes)],
        "precipitation_probability":[\(precip)]},
        "daily":{"time":[\(days.map { String(Int($0)) }.joined(separator: ","))],"weather_code":[2,61,0],
        "temperature_2m_max":[16.0,13.1,11.0],"temperature_2m_min":[8.4,7.0\(mismatched ? "" : ",5.5")],
        "sunrise":[\(Int(start) + 28_000),\(Int(start) + 114_400),\(Int(start) + 200_800)],
        "sunset":[\(Int(start) + 57_000),\(Int(start) + 143_400),\(Int(start) + 229_800)],
        "precipitation_probability_max":[45,80,5]}}
        """.utf8)
    }

    @Test func requestSendsOnlyAnApproximatePosition() throws {
        let url = try OpenMeteo.requestURL(latitude: 51.507_351, longitude: -0.127_758)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(url.scheme == "https" && url.host == "api.open-meteo.com")
        #expect(items.first { $0.name == "latitude" }?.value == "51.5")
        #expect(items.first { $0.name == "longitude" }?.value == "-0.1")
        #expect(Set(items.map(\.name)) == ["latitude", "longitude", "current", "hourly", "daily", "timezone", "timeformat", "forecast_days"])
        #expect(throws: OpenMeteo.Failure.invalidLocation) { try OpenMeteo.requestURL(latitude: 91, longitude: 0) }
        #expect(throws: OpenMeteo.Failure.invalidLocation) { try OpenMeteo.requestURL(latitude: .nan, longitude: 0) }
    }

    @Test func decodesAReply() throws {
        let fetched = Date(timeIntervalSince1970: 1_767_268_800 + 5 * 3_600)
        let s = try OpenMeteo.decode(Self.reply(), fetchedAt: fetched)
        #expect(s.temperature == 14.2 && s.condition == .partlyCloudy && s.isDay)
        #expect(s.latitude == 51.5 && s.longitude == -0.1)
        #expect(s.hours.count == 12 && s.hours.first!.time >= fetched.addingTimeInterval(-3_600))
        #expect(s.days.count == 3 && s.today?.high == 16 && s.today?.precipitationChance == 45)
        #expect(s.today!.sunrise < s.today!.sunset)
    }

    @Test func refusesMalformedOrImplausibleReplies() {
        #expect(throws: OpenMeteo.Failure.malformed) { try OpenMeteo.decode(Data("{}".utf8), fetchedAt: noon) }
        #expect(throws: OpenMeteo.Failure.malformed) { try OpenMeteo.decode(Data("<html>".utf8), fetchedAt: noon) }
        #expect(throws: OpenMeteo.Failure.malformed) { try OpenMeteo.decode(Self.reply(mismatched: true), fetchedAt: noon) }
        #expect(throws: OpenMeteo.Failure.implausible) { try OpenMeteo.decode(Self.reply(temp: 140), fetchedAt: noon) }
        #expect(throws: OpenMeteo.Failure.implausible) { try OpenMeteo.decode(Self.reply(code: 300), fetchedAt: noon) }
        #expect(throws: OpenMeteo.Failure.malformed) { try OpenMeteo.decode(Data(count: 600_000), fetchedAt: noon) }
    }

    @Test func conditionsCoverEveryCode() {
        for code in [0, 1, 2, 3, 45, 48, 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99] {
            #expect(WeatherCondition(code: code) != .unknown, "code \(code)")
        }
        #expect(WeatherCondition(code: 4) == .unknown)
        #expect(WeatherCondition(code: 0).symbol(isDay: false) == "moon.stars.fill")
    }

    @Test func refreshesRarely() {
        let t = noon
        #expect(WeatherPolicy.shouldFetch(lastFetch: nil, now: t, constrained: true, userAsked: false))
        #expect(!WeatherPolicy.shouldFetch(lastFetch: t.addingTimeInterval(-20 * 60), now: t, constrained: false, userAsked: false))
        #expect(WeatherPolicy.shouldFetch(lastFetch: t.addingTimeInterval(-31 * 60), now: t, constrained: false, userAsked: false))
        #expect(!WeatherPolicy.shouldFetch(lastFetch: t.addingTimeInterval(-60 * 60), now: t, constrained: true, userAsked: false))
        #expect(!WeatherPolicy.shouldFetch(lastFetch: t.addingTimeInterval(-5 * 60), now: t, constrained: false, userAsked: true))
        #expect(WeatherPolicy.shouldFetch(lastFetch: t.addingTimeInterval(-11 * 60), now: t, constrained: true, userAsked: true))
        #expect(WeatherPolicy.shouldFetch(lastFetch: t.addingTimeInterval(3_600), now: t, constrained: false, userAsked: false)) // clock moved back
    }

    @Test func staleWeatherIsHiddenAndSpokenPlainly() throws {
        let s = try OpenMeteo.decode(Self.reply(), fetchedAt: noon)
        #expect(WeatherPolicy.isDisplayable(s, now: noon.addingTimeInterval(3_600)))
        #expect(!WeatherPolicy.isDisplayable(s, now: noon.addingTimeInterval(7 * 3_600)))
        let line = WeatherPolicy.spokenLine(s) { "\(Int($0.rounded())) degrees" }
        #expect(line == "It's 14 degrees and partly cloudy, with a high of 16 degrees and a low of 8 degrees. There's a 45 percent chance of rain or snow.")
    }

    @Test func snapshotsRoundTripForTheCache() throws {
        let s = try OpenMeteo.decode(Self.reply(), fetchedAt: noon)
        let back = try JSONDecoder().decode(WeatherSnapshot.self, from: JSONEncoder().encode(s))
        #expect(back == s)
    }
}

import SwiftUI

struct DayForecast: Identifiable, Hashable {
    var key: String
    var date: Date
    var code: Int
    var high: Double
    var low: Double
    var rainChance: Int?

    var id: String { key }
}

struct WeatherSnapshot {
    var temperature: Double
    var feelsLike: Double
    var code: Int
    var isDay: Bool
    var wind: Double
    var sunrise: Date?
    var sunset: Date?
    var days: [DayForecast]
    var fetchedAt: Date

    var today: DayForecast? { days.first }
}

struct PlaceResult: Identifiable, Hashable {
    var id: Int
    var name: String
    var region: String
    var country: String
    var latitude: Double
    var longitude: Double

    var label: String {
        [name, region, country].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// WMO weather codes, as returned by Open-Meteo.
enum WeatherCode {
    static func symbol(_ code: Int, isDay: Bool = true) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67: return "cloud.rain.fill"
        case 71...77: return "cloud.snow.fill"
        case 80...82: return "cloud.heavyrain.fill"
        case 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func text(_ code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61, 63: return "Rain"
        case 65...67: return "Heavy rain"
        case 71...77: return "Snow"
        case 80...82: return "Showers"
        case 85, 86: return "Snow showers"
        case 95...99: return "Thunderstorm"
        default: return "Cloudy"
        }
    }
}

/// Weather from Open-Meteo (free, no account or key). The city is looked up once
/// and its coordinates are kept in settings.
final class WeatherService: ObservableObject {
    static let shared = WeatherService()

    @Published var snapshot: WeatherSnapshot? = nil
    @Published var isLoading = false
    @Published var problem: String? = nil

    private var loadedFor = ""

    private init() {}

    private struct ForecastResponse: Decodable {
        struct Current: Decodable {
            let temperature: Double
            let apparent: Double?
            let code: Int?
            let isDay: Int?
            let wind: Double?

            enum CodingKeys: String, CodingKey {
                case temperature = "temperature_2m"
                case apparent = "apparent_temperature"
                case code = "weather_code"
                case isDay = "is_day"
                case wind = "wind_speed_10m"
            }
        }

        struct Daily: Decodable {
            let time: [String]
            let code: [Int?]?
            let high: [Double?]?
            let low: [Double?]?
            let rain: [Double?]?
            let sunrise: [String?]?
            let sunset: [String?]?

            enum CodingKeys: String, CodingKey {
                case time
                case code = "weather_code"
                case high = "temperature_2m_max"
                case low = "temperature_2m_min"
                case rain = "precipitation_probability_max"
                case sunrise
                case sunset
            }
        }

        let timezone: String?
        let current: Current
        let daily: Daily
    }

    private struct PlaceResponse: Decodable {
        struct Place: Decodable {
            let id: Int
            let name: String
            let latitude: Double
            let longitude: Double
            let country: String?
            let admin1: String?
        }

        let results: [Place]?
    }

    /// Refreshes when there is nothing yet, the data is older than 20 minutes,
    /// or the location or unit changed.
    @MainActor
    func refreshIfNeeded() async {
        let settings = AppStore.shared.data.settings
        let signature = "\(settings.city)|\(settings.latitude ?? 0)|\(settings.longitude ?? 0)|\(settings.useFahrenheit)"
        if let snapshot, signature == loadedFor, Date().timeIntervalSince(snapshot.fetchedAt) < 20 * 60 {
            return
        }
        await refresh()
    }

    @MainActor
    func refresh() async {
        guard !isLoading else { return }
        var settings = AppStore.shared.data.settings
        let city = settings.city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !city.isEmpty || settings.latitude != nil else {
            snapshot = nil
            problem = "Choose a city in Settings to see the weather."
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            if settings.latitude == nil || settings.longitude == nil {
                let places = try await lookUp(city)
                guard let place = places.first else {
                    problem = "Couldn't find \u{201C}\(city)\u{201D}. Check the city in Settings."
                    return
                }
                AppStore.shared.data.settings.latitude = place.latitude
                AppStore.shared.data.settings.longitude = place.longitude
                AppStore.shared.data.settings.city = place.name
                settings = AppStore.shared.data.settings
            }
            guard let latitude = settings.latitude, let longitude = settings.longitude else { return }

            var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
            components.queryItems = [
                URLQueryItem(name: "latitude", value: String(latitude)),
                URLQueryItem(name: "longitude", value: String(longitude)),
                URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m"),
                URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"),
                URLQueryItem(name: "timezone", value: "auto"),
                URLQueryItem(name: "forecast_days", value: "5"),
                URLQueryItem(name: "temperature_unit", value: settings.useFahrenheit ? "fahrenheit" : "celsius")
            ]
            guard let url = components.url else { return }
            let (raw, _) = try await URLSession.shared.data(from: url)
            let response = try JSONDecoder().decode(ForecastResponse.self, from: raw)

            let zone = response.timezone.flatMap { TimeZone(identifier: $0) } ?? TimeZone.current
            let dayParser = DateFormatter()
            dayParser.locale = Locale(identifier: "en_US_POSIX")
            dayParser.timeZone = zone
            dayParser.dateFormat = "yyyy-MM-dd"
            let minuteParser = DateFormatter()
            minuteParser.locale = Locale(identifier: "en_US_POSIX")
            minuteParser.timeZone = zone
            minuteParser.dateFormat = "yyyy-MM-dd'T'HH:mm"

            var days: [DayForecast] = []
            let daily = response.daily
            for (index, key) in daily.time.enumerated() {
                guard let date = dayParser.date(from: key) else { continue }
                func value<T>(_ list: [T?]?) -> T? {
                    guard let list, index < list.count else { return nil }
                    return list[index]
                }
                let rain: Double? = value(daily.rain)
                days.append(DayForecast(
                    key: key,
                    date: date,
                    code: value(daily.code) ?? 3,
                    high: value(daily.high) ?? response.current.temperature,
                    low: value(daily.low) ?? response.current.temperature,
                    rainChance: rain.map { Int($0.rounded()) }
                ))
            }

            let sunriseText: String? = daily.sunrise?.first ?? nil
            let sunsetText: String? = daily.sunset?.first ?? nil

            snapshot = WeatherSnapshot(
                temperature: response.current.temperature,
                feelsLike: response.current.apparent ?? response.current.temperature,
                code: response.current.code ?? 3,
                isDay: (response.current.isDay ?? 1) == 1,
                wind: response.current.wind ?? 0,
                sunrise: sunriseText.flatMap { minuteParser.date(from: $0) },
                sunset: sunsetText.flatMap { minuteParser.date(from: $0) },
                days: days,
                fetchedAt: Date()
            )
            problem = nil
            loadedFor = "\(settings.city)|\(settings.latitude ?? 0)|\(settings.longitude ?? 0)|\(settings.useFahrenheit)"
        } catch {
            if snapshot == nil {
                problem = "Weather is unavailable right now. It will retry on its own."
            }
        }
    }

    /// Finds places matching a city name.
    func lookUp(_ name: String) async throws -> [PlaceResult] {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "count", value: "6"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components.url else { return [] }
        let (raw, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(PlaceResponse.self, from: raw)
        return (response.results ?? []).map {
            PlaceResult(id: $0.id, name: $0.name, region: $0.admin1 ?? "", country: $0.country ?? "",
                        latitude: $0.latitude, longitude: $0.longitude)
        }
    }
}

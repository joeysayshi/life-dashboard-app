import SwiftUI

// The full Weather screen's data: now (with feels-like, humidity, wind, UV, pressure, visibility),
// rain in the next two hours, 48 hours, 10 days with sunrise and UV, and air quality, for your
// home city and any other places you add. From Open-Meteo, like the small weather on Home
// (free, no account, only the place's coordinates are sent).

struct WeatherPlace: Codable, Hashable, Identifiable {
    var name: String
    var latitude: Double
    var longitude: Double
    var id: String { "\(name)|\(latitude)|\(longitude)" }
}

struct WeatherHour: Hashable, Identifiable {
    var time: Date
    var temp: Double
    var code: Int
    var isDay: Bool
    var rainChance: Int?
    var id: Date { time }
}

struct WeatherDay: Hashable, Identifiable {
    var time: Date
    var code: Int
    var high: Double
    var low: Double
    var rainChance: Int?
    var rain: Double?
    var uv: Double?
    var wind: Double?
    var sunrise: Date?
    var sunset: Date?
    var feelsHigh: Double?
    var id: Date { time }
}

struct WeatherFull {
    var place: WeatherPlace
    var fahrenheit: Bool
    var temp: Double
    var feelsLike: Double
    var code: Int
    var isDay: Bool
    var humidity: Int?
    var wind: Double?
    var windDirection: Double?
    var gusts: Double?
    var pressure: Double?
    var uv: Double?
    var visibility: Double?
    var dewPoint: Double?
    var cloud: Int?
    var rainSoon: String?
    var airQuality: Int?
    var hours: [WeatherHour]
    var days: [WeatherDay]
    var yesterdayHigh: Double?
    var yesterdayFeelsHigh: Double?
    var fetched: Date

    var airText: String? {
        guard let aqi = airQuality else { return nil }
        switch aqi {
        case ..<51: return "Good"
        case ..<101: return "Moderate"
        case ..<151: return "Unhealthy for sensitive groups"
        case ..<201: return "Unhealthy"
        case ..<301: return "Very unhealthy"
        default: return "Hazardous"
        }
    }

    /// One plain sentence about the day.
    var summary: String {
        var parts: [String] = []
        let unit = fahrenheit ? "°F" : "°"
        if let today = days.first {
            parts.append("\(WeatherCode.text(today.code)) today, high \(Int(today.high.rounded()))\(unit), low \(Int(today.low.rounded()))\(unit).")
            if let chance = today.rainChance, chance >= 40 { parts.append("\(chance)% chance of rain.") }
            if let uv = today.uv, uv >= 8 { parts.append("UV is very high, so cover up in the middle of the day.") }
        }
        if let rainSoon { parts.append(rainSoon) }
        if let wind = gusts, wind >= 50 { parts.append("Gusty, up to \(Int(wind)) km/h.") }
        if let tomorrow = days.dropFirst().first, let today = days.first {
            let change = tomorrow.high - today.high
            if change >= 5 { parts.append("Warmer tomorrow (\(Int(tomorrow.high.rounded()))\(unit)).") }
            if change <= -5 { parts.append("Cooler tomorrow (\(Int(tomorrow.high.rounded()))\(unit)).") }
        }
        return parts.joined(separator: " ")
    }

    var windText: String? {
        guard let direction = windDirection else { return nil }
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return names[Int((direction / 45).rounded()) % 8]
    }
}

@MainActor
final class WeatherDetail: ObservableObject {
    static let shared = WeatherDetail()

    @Published private(set) var forecasts: [String: WeatherFull] = [:]
    @Published private(set) var loading = Set<String>()
    @Published var problem: String?
    @Published private(set) var problems: [String: String] = [:]
    private var inFlight: [String: Task<WeatherFull, Error>] = [:]
    @Published private(set) var places: [WeatherPlace] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: "weather.places"),
           let saved = try? JSONDecoder().decode([WeatherPlace].self, from: data) {
            places = saved
        }
    }

    /// Your city from Settings, then the places you've added.
    var allPlaces: [WeatherPlace] {
        let settings = AppStore.shared.data.settings
        var list: [WeatherPlace] = []
        if let lat = settings.latitude, let lon = settings.longitude {
            list.append(WeatherPlace(name: settings.city.isEmpty ? "Home" : settings.city, latitude: lat, longitude: lon))
        }
        return list + places.filter { place in !list.contains(where: { $0.id == place.id }) }
    }

    func add(_ result: PlaceResult) {
        let place = WeatherPlace(name: result.name, latitude: result.latitude, longitude: result.longitude)
        guard !places.contains(where: { $0.id == place.id }) else { return }
        places.append(place)
        persist()
        Task { await load(place, force: true) }
    }

    func remove(_ place: WeatherPlace) {
        places.removeAll { $0.id == place.id }
        forecasts[place.id] = nil
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(places) { UserDefaults.standard.set(data, forKey: "weather.places") }
    }

    // MARK: Loading

    private struct Forecast: Decodable, Sendable {
        struct Current: Decodable {
            var temperature_2m: Double
            var apparent_temperature: Double?
            var weather_code: Int?
            var is_day: Int?
            var relative_humidity_2m: Double?
            var wind_speed_10m: Double?
            var wind_direction_10m: Double?
            var wind_gusts_10m: Double?
            var pressure_msl: Double?
            var cloud_cover: Double?
        }
        struct Hourly: Decodable {
            var time: [String]
            var temperature_2m: [Double?]?
            var weather_code: [Int?]?
            var is_day: [Int?]?
            var precipitation_probability: [Double?]?
            var uv_index: [Double?]?
            var visibility: [Double?]?
            var dew_point_2m: [Double?]?
        }
        struct Daily: Decodable {
            var time: [String]
            var weather_code: [Int?]?
            var temperature_2m_max: [Double?]?
            var apparent_temperature_max: [Double?]?
            var temperature_2m_min: [Double?]?
            var precipitation_probability_max: [Double?]?
            var precipitation_sum: [Double?]?
            var uv_index_max: [Double?]?
            var wind_speed_10m_max: [Double?]?
            var sunrise: [String?]?
            var sunset: [String?]?
        }
        struct Minutely: Decodable {
            var time: [String]
            var precipitation: [Double?]?
        }
        var timezone: String?
        var current: Current
        var hourly: Hourly
        var daily: Daily
        var minutely_15: Minutely?
    }

    private struct Air: Decodable, Sendable {
        struct Current: Decodable { var us_aqi: Double? }
        var current: Current?
    }

    func loadAll(force: Bool = false) async {
        for place in allPlaces { await load(place, force: force) }
    }

    /// Loads one place. Requests from the screen and the iPhone at the same time share one download,
    /// and the download carries on even if the screen that asked goes away.
    func load(_ place: WeatherPlace, force: Bool = false) async {
        if !force, let existing = forecasts[place.id], Date().timeIntervalSince(existing.fetched) < 15 * 60 { return }
        let task: Task<WeatherFull, Error>
        if let running = inFlight[place.id] {
            task = running
        } else {
            let fahrenheit = AppStore.shared.data.settings.useFahrenheit
            task = Task.detached { try await WeatherDetail.fetch(place, fahrenheit: fahrenheit) }
            inFlight[place.id] = task
            loading.insert(place.id)
        }
        do {
            let full = try await task.value
            forecasts[place.id] = full
            problems[place.id] = nil
            problem = nil
        } catch {
            let text = "Couldn't get the weather for \(place.name) (\(error.localizedDescription))."
            problems[place.id] = text
            problem = text
        }
        if inFlight[place.id] == task { inFlight[place.id] = nil }
        loading.remove(place.id)
    }

    /// Its own connection pool, so a stuck connection elsewhere in the app can't hold the weather up.
    nonisolated private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 40
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    nonisolated private static func fetch(_ place: WeatherPlace, fahrenheit: Bool) async throws -> WeatherFull {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(place.latitude)),
            URLQueryItem(name: "longitude", value: String(place.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day,relative_humidity_2m,wind_speed_10m,wind_direction_10m,wind_gusts_10m,pressure_msl,cloud_cover"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,is_day,precipitation_probability,uv_index,visibility,dew_point_2m"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,apparent_temperature_max,precipitation_probability_max,precipitation_sum,uv_index_max,wind_speed_10m_max,sunrise,sunset"),
            URLQueryItem(name: "minutely_15", value: "precipitation"),
            URLQueryItem(name: "forecast_minutely_15", value: "8"),
            URLQueryItem(name: "past_days", value: "1"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "10"),
            URLQueryItem(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius")
        ]
        var result: (Data, URLResponse)
        do {
            result = try await session.data(for: URLRequest(url: components.url!, timeoutInterval: 30))
        } catch {
            // The full forecast stalled: ask for a lighter one (no 15-minute rain, 7 days).
            components.queryItems = components.queryItems?
                .filter { !$0.name.hasPrefix("minutely_15") && $0.name != "forecast_minutely_15" }
                .map { $0.name == "forecast_days" ? URLQueryItem(name: "forecast_days", value: "7") : $0 }
            result = try await session.data(for: URLRequest(url: components.url!, timeoutInterval: 30))
        }
        let (raw, response) = result
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "Weather", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "the weather service answered \(http.statusCode)"])
        }
        let f: Forecast
        do { f = try JSONDecoder().decode(Forecast.self, from: raw) } catch {
            throw NSError(domain: "Weather", code: 1, userInfo: [NSLocalizedDescriptionKey: "unexpected answer: \(error)"])
        }
        let zone = f.timezone.flatMap(TimeZone.init(identifier:)) ?? .current
        let minute = DateFormatter()
        minute.locale = Locale(identifier: "en_US_POSIX"); minute.timeZone = zone; minute.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let dayFormat = DateFormatter()
        dayFormat.locale = Locale(identifier: "en_US_POSIX"); dayFormat.timeZone = zone; dayFormat.dateFormat = "yyyy-MM-dd"
        func at<T>(_ list: [T?]?, _ i: Int) -> T? { guard let list, i < list.count else { return nil }; return list[i] }
        let todayKey = dayFormat.string(from: Date())

        var hours: [WeatherHour] = []
        var nowIndex: Int?
        for (i, text) in f.hourly.time.enumerated() {
            guard let time = minute.date(from: text), time >= Date().addingTimeInterval(-3600) else { continue }
            if nowIndex == nil { nowIndex = i }
            hours.append(WeatherHour(time: time, temp: at(f.hourly.temperature_2m, i) ?? f.current.temperature_2m,
                                     code: at(f.hourly.weather_code, i) ?? 3, isDay: (at(f.hourly.is_day, i) ?? 1) == 1,
                                     rainChance: at(f.hourly.precipitation_probability, i).map { Int($0.rounded()) }))
            if hours.count == 48 { break }
        }
        var days: [WeatherDay] = []
        var yesterdayHigh: Double?
        var yesterdayFeels: Double?
        for (i, key) in f.daily.time.enumerated() {
            let d = f.daily
            if key < todayKey {
                yesterdayHigh = at(d.temperature_2m_max, i)
                yesterdayFeels = at(d.apparent_temperature_max, i)
                continue
            }
            guard let date = dayFormat.date(from: key) else { continue }
            days.append(WeatherDay(time: date, code: at(d.weather_code, i) ?? 3,
                                   high: at(d.temperature_2m_max, i) ?? 0, low: at(d.temperature_2m_min, i) ?? 0,
                                   rainChance: at(d.precipitation_probability_max, i).map { Int($0.rounded()) },
                                   rain: at(d.precipitation_sum, i), uv: at(d.uv_index_max, i), wind: at(d.wind_speed_10m_max, i),
                                   sunrise: at(d.sunrise, i).flatMap { minute.date(from: $0) },
                                   sunset: at(d.sunset, i).flatMap { minute.date(from: $0) },
                                   feelsHigh: at(d.apparent_temperature_max, i)))
        }

        var rainSoon: String?
        if let m = f.minutely_15 {
            let slots = m.time.enumerated().compactMap { i, t -> (Date, Double)? in
                guard let time = minute.date(from: t), time > Date().addingTimeInterval(-900), time < Date().addingTimeInterval(2.5 * 3600) else { return nil }
                return (time, at(m.precipitation, i) ?? 0)
            }
            if (slots.first?.1 ?? 0) > 0.05 {
                if let stop = slots.first(where: { $0.1 <= 0.05 }) {
                    rainSoon = "Rain easing in about \(max(15, Int(stop.0.timeIntervalSinceNow / 60))) minutes."
                } else {
                    rainSoon = "Raining for the next two hours."
                }
            } else if let start = slots.first(where: { $0.1 > 0.05 }) {
                rainSoon = "Rain starting in about \(max(15, Int(start.0.timeIntervalSinceNow / 60))) minutes."
            }
        }

        var aqi: Int?
        var air = URLComponents(string: "https://air-quality-api.open-meteo.com/v1/air-quality")!
        air.queryItems = [URLQueryItem(name: "latitude", value: String(place.latitude)),
                          URLQueryItem(name: "longitude", value: String(place.longitude)),
                          URLQueryItem(name: "current", value: "us_aqi")]
        if let answer = try? await session.data(for: URLRequest(url: air.url!, timeoutInterval: 10)),
           let decoded = try? JSONDecoder().decode(Air.self, from: answer.0) {
            aqi = decoded.current?.us_aqi.map { Int($0.rounded()) }
        }

        let i = nowIndex ?? 0
        return WeatherFull(
            place: place, fahrenheit: fahrenheit, temp: f.current.temperature_2m,
            feelsLike: f.current.apparent_temperature ?? f.current.temperature_2m, code: f.current.weather_code ?? 3,
            isDay: (f.current.is_day ?? 1) == 1, humidity: f.current.relative_humidity_2m.map { Int($0.rounded()) },
            wind: f.current.wind_speed_10m, windDirection: f.current.wind_direction_10m, gusts: f.current.wind_gusts_10m,
            pressure: f.current.pressure_msl, uv: at(f.hourly.uv_index, i), visibility: at(f.hourly.visibility, i),
            dewPoint: at(f.hourly.dew_point_2m, i), cloud: f.current.cloud_cover.map { Int($0.rounded()) },
            rainSoon: rainSoon, airQuality: aqi, hours: hours, days: days,
            yesterdayHigh: yesterdayHigh, yesterdayFeelsHigh: yesterdayFeels, fetched: Date())
    }

    // MARK: The iPhone

    func handle(_ method: String, _ params: JSONValue) async throws -> JSONValue? {
        switch method {
        case "weather.get":
            let list = allPlaces
            guard !list.isEmpty else { throw LinkError("Choose a city in Settings on the Mac first.") }
            let index = min(max(Int(params["place"]?.double ?? 0), 0), list.count - 1)
            let place = list[index]
            await load(place)
            guard let w = forecasts[place.id] else { throw LinkError(problems[place.id] ?? "Weather is unavailable right now. Try again in a moment.") }
            let dto = ForecastDTO(
                place: place.name, places: list.map(\.name), fahrenheit: w.fahrenheit, temp: w.temp, feelsLike: w.feelsLike,
                code: w.code, isDay: w.isDay, summary: w.summary, humidity: w.humidity, wind: w.wind, windDirection: w.windDirection,
                gusts: w.gusts, pressure: w.pressure, uv: w.uv, visibility: w.visibility, dewPoint: w.dewPoint, cloud: w.cloud,
                rainSoon: w.rainSoon, airQuality: w.airQuality, airText: w.airText,
                hours: w.hours.map { ForecastHourDTO(time: $0.time.timeIntervalSince1970, temp: $0.temp, code: $0.code, isDay: $0.isDay, rainChance: $0.rainChance) },
                days: w.days.map { ForecastDayDTO(time: $0.time.timeIntervalSince1970, code: $0.code, high: $0.high, low: $0.low,
                                                 rainChance: $0.rainChance, rain: $0.rain, uv: $0.uv, wind: $0.wind,
                                                 sunrise: $0.sunrise?.timeIntervalSince1970, sunset: $0.sunset?.timeIntervalSince1970, feelsHigh: $0.feelsHigh) },
                yesterdayHigh: w.yesterdayHigh, yesterdayFeelsHigh: w.yesterdayFeelsHigh,
                fetched: w.fetched.timeIntervalSince1970)
            return try JSONValue.from(dto)
        default:
            throw LinkError("The Mac doesn't know that Weather step. Update Life Dashboard on the Mac.")
        }
    }
}

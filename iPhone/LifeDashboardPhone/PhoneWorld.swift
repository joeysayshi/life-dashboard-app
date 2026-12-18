import SwiftUI
import EventKit
import CoreLocation

// Weather and Calendar on the iPhone itself, for when the Mac is off or out of reach.

// MARK: - Weather (Open-Meteo, no account or key, the same service the Mac uses)

/// Weather straight from Open-Meteo. Used when the Mac can't be reached (otherwise the Mac's
/// weather is shown, as before). The place is the city set on the Mac (from the synced settings);
/// with "Use this iPhone's location for weather" on (weather.phoneLocation, off) it's where the
/// phone is instead. Only the coordinates are sent, rounded to about a kilometre.
@MainActor
final class PhoneWeather: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = PhoneWeather()

    struct Day: Identifiable, Equatable {
        var id: String
        var date: Date
        var code: Int
        var high: Double
        var low: Double
        var rain: Int
    }

    @Published private(set) var temperature: Double?
    @Published private(set) var feelsLike: Double?
    @Published private(set) var code = 3
    @Published private(set) var isDay = true
    @Published private(set) var days: [Day] = []
    @Published private(set) var place = ""
    @Published private(set) var fetched: Date?
    @Published private(set) var problem: String?

    static var usePhoneLocation: Bool {
        get { UserDefaults.standard.bool(forKey: "weather.phoneLocation") }
        set { UserDefaults.standard.set(newValue, forKey: "weather.phoneLocation") }
    }

    private let locator = CLLocationManager()
    private var located: CLLocation?

    private override init() {
        super.init()
        locator.delegate = self
        locator.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    var summary: String { WeatherCodes.text(code) }
    var symbol: String { WeatherCodes.symbol(code, isDay: isDay) }

    /// Fetches unless it did in the last 15 minutes.
    func refreshIfNeeded() async {
        if let fetched, Date().timeIntervalSince(fetched) < 15 * 60 { return }
        await refresh()
    }

    func refresh() async {
        var latitude: Double
        var longitude: Double
        if Self.usePhoneLocation, let here = await currentLocation() {
            latitude = here.coordinate.latitude
            longitude = here.coordinate.longitude
            place = "Here"
        } else if let mac = PhoneStore.shared.macLocation {
            (latitude, longitude) = mac
            place = PhoneStore.shared.city
        } else {
            // Sydney until the Mac's city has synced.
            (latitude, longitude) = (-33.87, 151.21)
            place = "Sydney"
        }
        latitude = (latitude * 100).rounded() / 100
        longitude = (longitude * 100).rounded() / 100
        var parts = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        parts.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "5"),
        ]
        do {
            let (raw, _) = try await URLSession.shared.data(from: parts.url!)
            guard let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
                  let current = json["current"] as? [String: Any] else { throw URLError(.badServerResponse) }
            temperature = (current["temperature_2m"] as? NSNumber)?.doubleValue
            feelsLike = (current["apparent_temperature"] as? NSNumber)?.doubleValue
            code = (current["weather_code"] as? NSNumber)?.intValue ?? 3
            isDay = ((current["is_day"] as? NSNumber)?.intValue ?? 1) == 1
            if let daily = json["daily"] as? [String: Any], let dates = daily["time"] as? [String] {
                let codes = daily["weather_code"] as? [NSNumber] ?? []
                let highs = daily["temperature_2m_max"] as? [NSNumber] ?? []
                let lows = daily["temperature_2m_min"] as? [NSNumber] ?? []
                let rain = daily["precipitation_probability_max"] as? [Any] ?? []
                let parse = DateFormatter()
                parse.locale = Locale(identifier: "en_US_POSIX")
                parse.dateFormat = "yyyy-MM-dd"
                days = dates.indices.compactMap { i in
                    guard i < codes.count, i < highs.count, i < lows.count, let date = parse.date(from: dates[i]) else { return nil }
                    return Day(id: dates[i], date: date, code: codes[i].intValue, high: highs[i].doubleValue, low: lows[i].doubleValue,
                               rain: (i < rain.count ? (rain[i] as? NSNumber)?.intValue : nil) ?? 0)
                }
            }
            fetched = Date()
            problem = nil
            WidgetSnapshot.update { snapshot in
                snapshot.temperature = temperature
                snapshot.weatherSymbol = symbol
                snapshot.weatherSummary = summary
                snapshot.high = days.first?.high
                snapshot.low = days.first?.low
                snapshot.city = place
            }
        } catch {
            problem = "Couldn't get the weather. Check the internet connection."
        }
    }

    /// A sentence for Joey.
    var spoken: String {
        guard let temperature else { return "No weather yet: \(problem ?? "still checking")." }
        var text = "\(place.isEmpty ? "" : place + ": ")\(Int(temperature.rounded())) degrees and \(summary.lowercased())"
        if let feelsLike { text += ", feels like \(Int(feelsLike.rounded()))" }
        text += "."
        for day in days.prefix(4) {
            text += " \(day.date.formatted(.dateTime.weekday(.wide))): \(WeatherCodes.text(day.code).lowercased()), \(Int(day.high.rounded())) high, \(Int(day.low.rounded())) low, \(day.rain)% chance of rain."
        }
        return text
    }

    // MARK: Location (only with the switch on)

    private var waiting: CheckedContinuation<CLLocation?, Never>?

    private func currentLocation() async -> CLLocation? {
        if let located, Date().timeIntervalSince(located.timestamp) < 30 * 60 { return located }
        switch locator.authorizationStatus {
        case .notDetermined:
            locator.requestWhenInUseAuthorization()
            return nil
        case .authorizedWhenInUse, .authorizedAlways:
            break
        default:
            return nil
        }
        guard waiting == nil else { return nil }
        return await withCheckedContinuation { continuation in
            waiting = continuation
            locator.requestLocation()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in
            self.located = last
            self.waiting?.resume(returning: last)
            self.waiting = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.waiting?.resume(returning: nil)
            self.waiting = nil
        }
    }
}

/// Open-Meteo's weather codes, as on the Mac (WeatherService.swift).
enum WeatherCodes {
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

// MARK: - Calendar (the iPhone's own Calendar, through EventKit)

@MainActor
final class PhoneCalendar: ObservableObject {
    static let shared = PhoneCalendar()

    @Published private(set) var events: [EventDTO] = []
    @Published private(set) var allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess

    private let store = EKEventStore()

    var status: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }

    /// Asks once (the first time it's needed), then reads today's events.
    func refresh() async {
        if status == .notDetermined {
            allowed = (try? await store.requestFullAccessToEvents()) ?? false
        } else {
            allowed = status == .fullAccess
        }
        guard allowed else { events = []; return }
        events = upcoming(days: 1)
        let next = upcoming(days: 7).first { !$0.allDay && $0.end > Date().timeIntervalSince1970 }
        WidgetSnapshot.update { snapshot in
            snapshot.nextEvent = next?.title
            snapshot.nextEventStart = next.map { Date(timeIntervalSince1970: $0.start) }
        }
    }

    /// Events from the start of today for this many days.
    func upcoming(days: Int) -> [EventDTO] {
        guard allowed else { return [] }
        let start = Calendar.current.startOfDay(for: Date())
        guard let end = Calendar.current.date(byAdding: .day, value: max(1, days), to: start) else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).sorted { $0.startDate < $1.startDate }.map { event in
            EventDTO(id: event.eventIdentifier ?? UUID().uuidString, title: event.title ?? "Event",
                     start: event.startDate.timeIntervalSince1970, end: event.endDate.timeIntervalSince1970,
                     allDay: event.isAllDay, calendar: event.calendar?.title ?? "", location: event.location ?? "")
        }
    }

    /// The next event that hasn't finished, for Mission Control.
    var next: EventDTO? {
        upcoming(days: 7).first { !$0.allDay && $0.end > Date().timeIntervalSince1970 }
    }

    /// Adds an event to the default calendar (Joey's add_calendar_event tool).
    func add(title: String, start: Date, end: Date?, location: String?) throws -> String {
        guard allowed else { throw GoogleCore.Problem(errorDescription: "Calendar access is off for Life Dashboard. Turn it on in the iPhone's Settings, Privacy, Calendars.") }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = end ?? start.addingTimeInterval(3600)
        if let location, !location.isEmpty { event.location = location }
        event.calendar = store.defaultCalendarForNewEvents
        try store.save(event, span: .thisEvent)
        return "Added \u{201C}\(title)\u{201D} on \(start.formatted(date: .abbreviated, time: .shortened))."
    }
}

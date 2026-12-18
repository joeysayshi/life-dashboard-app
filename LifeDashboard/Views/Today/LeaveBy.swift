import SwiftUI
import Combine
import EventKit
import MapKit
import UserNotifications

// MARK: - Leave by

/// Works out how long it takes to get to your next calendar event that has a place, and when to
/// leave for it. It uses Apple Maps (MapKit), so it stays off until Joey switches it on: the event's
/// place and where the trip starts (home, or the iPhone when Tap In says you're out) go to Apple to
/// plan the route. Nothing else leaves the Mac, and only the settings are saved.
@MainActor
final class LeaveBy: ObservableObject {
    static let shared = LeaveBy()

    /// How Joey gets there.
    enum Travel: String, CaseIterable, Identifiable {
        case car, transit, walk

        var id: String { rawValue }

        var name: String {
            switch self {
            case .car: return "Car"
            case .transit: return "Public transport"
            case .walk: return "Walking"
            }
        }

        var symbol: String {
            switch self {
            case .car: return "car.fill"
            case .transit: return "tram.fill"
            case .walk: return "figure.walk"
            }
        }

        /// "23 min by car".
        var phrase: String {
            switch self {
            case .car: return "by car"
            case .transit: return "by public transport"
            case .walk: return "on foot"
            }
        }

        var mapKit: MKDirectionsTransportType {
            switch self {
            case .car: return .automobile
            case .transit: return .transit
            case .walk: return .walking
            }
        }

        var mapsMode: String {
            switch self {
            case .car: return MKLaunchOptionsDirectionsModeDriving
            case .transit: return MKLaunchOptionsDirectionsModeTransit
            case .walk: return MKLaunchOptionsDirectionsModeWalking
            }
        }

        /// Apple Maps' dirflg in a maps:// link.
        var mapsFlag: String {
            switch self {
            case .car: return "d"
            case .transit: return "r"
            case .walk: return "w"
            }
        }
    }

    /// The next event (in the coming 18 hours) that has a place you have to get to.
    struct Stop: Equatable {
        /// Event, start time and place together, so a moved or changed event counts as new.
        var key: String
        var title: String
        var start: Date
        var place: String
        var color: Color
        var latitude: Double?
        var longitude: Double?

        /// The first line of the place ("Bondi Icebergs" out of "Bondi Icebergs\n1 Notts Ave…").
        var placeName: String {
            place.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespaces) ?? place
        }
    }

    /// The worked-out trip to the current stop.
    struct Trip: Equatable {
        var stopKey: String
        var mode: Travel
        /// Seconds on the road.
        var travel: TimeInterval
        var metres: Double
        /// True when it starts where the iPhone is rather than at home.
        var fromPhone: Bool
    }

    @Published private(set) var stop: Stop?
    @Published private(set) var trip: Trip?
    /// Why there's no trip ("Apple Maps couldn't find …"), shown on the panel.
    @Published private(set) var problem: String?
    /// The event is at home (or right where the trip would start), so there's nowhere to go.
    @Published private(set) var atDestination = false
    @Published private(set) var isWorking = false

    /// Work out travel times with Apple Maps. Off until switched on (Today panel or Settings, General, Maps).
    @Published var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: "maps.travel")
            if isOn { showOnToday = true }
            Task { await refresh(force: true) }
        }
    }

    /// Show the Leave by panel on Today. "Not now" on the panel switches it off.
    @Published var showOnToday: Bool {
        didSet { defaults.set(showOnToday, forKey: "maps.today") }
    }

    @Published var travel: Travel {
        didSet {
            defaults.set(travel.rawValue, forKey: "maps.transport")
            guard travel != oldValue else { return }
            trip = nil
            problem = nil
            Task { await refresh(force: true) }
        }
    }

    /// Minutes to spare on top of the travel time (parking, finding the door).
    @Published var spareMinutes: Int {
        didSet { defaults.set(spareMinutes, forKey: "maps.spare") }
    }

    /// A Mac notification 10 minutes before it's time to leave (not while Tap In is Away).
    @Published var remind: Bool {
        didSet { defaults.set(remind, forKey: "maps.remind") }
    }

    private let defaults = UserDefaults.standard
    private let store = EKEventStore()
    private var ticker: AnyCancellable?
    private var observer: NSObjectProtocol?
    /// Places already found this session, so each one is looked up only once.
    private var places: [String: CLLocationCoordinate2D] = [:]
    private var destination: CLLocationCoordinate2D?
    private var lastTry: (key: String, mode: Travel, at: Date)?

    private init() {
        let saved = UserDefaults.standard
        isOn = saved.bool(forKey: "maps.travel")
        showOnToday = saved.object(forKey: "maps.today") as? Bool ?? true
        travel = Travel(rawValue: saved.string(forKey: "maps.transport") ?? "") ?? .car
        spareMinutes = saved.object(forKey: "maps.spare") as? Int ?? 5
        remind = saved.object(forKey: "maps.remind") as? Bool ?? true
        // Once a minute: pick up the next event, keep the trip fresh and send the reminder on time.
        ticker = Timer.publish(every: 60, on: .main, in: .common).autoconnect().sink { _ in
            Task { @MainActor in await LeaveBy.shared.refresh() }
        }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in await LeaveBy.shared.refresh() }
        }
    }

    /// When to walk out the door: the start, minus the trip, minus the spare minutes.
    var leaveAt: Date? {
        guard let stop, let trip, trip.stopKey == stop.key else { return nil }
        return stop.start.addingTimeInterval(-trip.travel - Double(spareMinutes) * 60)
    }

    /// "23 min by car from home · 12 km".
    var tripLine: String? {
        guard let trip else { return nil }
        var line = "\(FindMyStore.duration(trip.travel)) \(trip.mode.phrase) from \(trip.fromPhone ? "where your iPhone is" : "home")"
        if trip.metres > 0 { line += " · " + FindMyStore.distance(trip.metres) }
        return line
    }

    // MARK: Working it out

    /// Finds the next event with a place and, when switched on, works out the trip. The route is asked
    /// for again every 10 minutes in the 3 hours before the event, and every hour before that.
    func refresh(force: Bool = false) async {
        guard isOn || showOnToday else { return }
        let next = findStop()
        if next != stop {
            stop = next
            trip = nil
            problem = nil
            atDestination = false
            destination = nil
        }
        guard isOn, let next, !isWorking else { return }
        let window: TimeInterval = next.start.timeIntervalSinceNow < 3 * 3600 ? 600 : 3600
        if !force, let lastTry, lastTry.key == next.key, lastTry.mode == travel,
           Date().timeIntervalSince(lastTry.at) < window {
            checkReminder()
            return
        }
        let mode = travel
        lastTry = (key: next.key, mode: mode, at: Date())
        isWorking = true
        defer { isWorking = false }

        guard let origin = startingPoint() else {
            problem = "Set your city in Settings, Weather, so trips can start from home."
            return
        }
        guard let target = await coordinate(for: next, near: origin.coordinate) else {
            if stop?.key == next.key { problem = "Apple Maps couldn't find “\(next.placeName)”." }
            return
        }
        guard stop?.key == next.key else { return }
        destination = target
        let apart = CLLocation(latitude: origin.coordinate.latitude, longitude: origin.coordinate.longitude)
            .distance(from: CLLocation(latitude: target.latitude, longitude: target.longitude))
        if apart < 200 {
            atDestination = true
            trip = nil
            problem = nil
            return
        }
        atDestination = false

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin.coordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: target))
        request.transportType = mode.mapKit
        if mode == .transit {
            // Public transport depends on the timetable, so plan to arrive with the spare minutes left.
            request.arrivalDate = next.start.addingTimeInterval(-Double(spareMinutes) * 60)
        } else {
            // Traffic around when you'd actually leave.
            request.departureDate = max(Date(), next.start.addingTimeInterval(-3600))
        }
        do {
            let eta = try await MKDirections(request: request).calculateETA()
            guard stop?.key == next.key, travel == mode else { return }
            trip = Trip(stopKey: next.key, mode: mode, travel: eta.expectedTravelTime,
                        metres: eta.distance, fromPhone: origin.fromPhone)
            problem = nil
        } catch {
            guard stop?.key == next.key, travel == mode else { return }
            trip = nil
            problem = "Apple Maps couldn't find a route \(mode.phrase) to “\(next.placeName)”."
        }
        checkReminder()
    }

    /// The first event in the next 18 hours that hasn't started and has a real place (not a video call).
    private func findStop() -> Stop? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let now = Date()
        let predicate = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(18 * 3600), calendars: nil)
        let upcoming = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.status != .canceled && ($0.startDate ?? .distantPast) > now }
            .sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
        for event in upcoming {
            let place = (event.location ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let geo = event.structuredLocation?.geoLocation
            guard !place.isEmpty || geo != nil, !Self.isOnline(place) else { continue }
            guard let start = event.startDate else { continue }
            let name = place.isEmpty ? (event.structuredLocation?.title ?? "the event") : place
            return Stop(
                key: "\(event.eventIdentifier ?? event.calendarItemIdentifier)|\(Int(start.timeIntervalSince1970))|\(name)",
                title: event.title ?? "Untitled",
                start: start,
                place: name,
                color: Color(nsColor: event.calendar?.color ?? .systemGray),
                latitude: geo?.coordinate.latitude,
                longitude: geo?.coordinate.longitude
            )
        }
        return nil
    }

    /// Video calls and links aren't places you travel to.
    private static func isOnline(_ place: String) -> Bool {
        let text = place.lowercased()
        let words = ["http", "www.", "zoom", "meet.google", "teams.microsoft", "microsoft teams", "webex",
                     "facetime", "skype", "online", "video call", "phone call", "discord"]
        return words.contains { text.contains($0) }
    }

    /// Home, unless Tap In says you're out and the iPhone shared where it is in the last half hour.
    private func startingPoint() -> (coordinate: CLLocationCoordinate2D, fromPhone: Bool)? {
        let findMy = FindMyStore.shared
        if TapIn.shared.state == .away, let phone = findMy.phone,
           Date().timeIntervalSince(phone.at) < 30 * 60, (findMy.distanceFromHome ?? .infinity) > 300 {
            return (phone.coordinate, true)
        }
        if let home = findMy.home { return (home, false) }
        return nil
    }

    /// Where the event is: from the calendar when it saved the spot, otherwise looked up in Apple Maps
    /// near where the trip starts.
    private func coordinate(for stop: Stop, near origin: CLLocationCoordinate2D) async -> CLLocationCoordinate2D? {
        if let latitude = stop.latitude, let longitude = stop.longitude {
            return .init(latitude: latitude, longitude: longitude)
        }
        if let known = places[stop.place] { return known }
        let query = stop.place.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(center: origin, latitudinalMeters: 150_000, longitudinalMeters: 150_000)
        if let item = try? await MKLocalSearch(request: request).start().mapItems.first {
            let found = item.placemark.coordinate
            places[stop.place] = found
            return found
        }
        if let mark = try? await CLGeocoder().geocodeAddressString(query).first, let location = mark.location {
            places[stop.place] = location.coordinate
            return location.coordinate
        }
        return nil
    }

    // MARK: Actions

    /// Directions in Apple Maps, the same way you're travelling.
    func openDirections() {
        guard let stop else { return }
        if let destination {
            let item = MKMapItem(placemark: MKPlacemark(coordinate: destination))
            item.name = stop.placeName
            var items = [item]
            if let origin = startingPoint() {
                let start = MKMapItem(placemark: MKPlacemark(coordinate: origin.coordinate))
                start.name = origin.fromPhone ? "Your iPhone" : "Home"
                items.insert(start, at: 0)
            }
            MKMapItem.openMaps(with: items, launchOptions: [MKLaunchOptionsDirectionsModeKey: travel.mapsMode])
        } else {
            var link = URLComponents()
            link.scheme = "maps"
            link.host = ""
            link.queryItems = [URLQueryItem(name: "daddr", value: stop.place), URLQueryItem(name: "dirflg", value: travel.mapsFlag)]
            if let url = link.url { NSWorkspace.shared.open(url) }
        }
    }

    /// One notification per event, 10 minutes before it's time to leave.
    private func checkReminder() {
        guard isOn, remind, let stop, let leaveAt, let line = tripLine else { return }
        let now = Date()
        let lead = leaveAt.timeIntervalSince(now)
        guard lead <= 10 * 60, lead > -15 * 60, stop.start > now else { return }
        let id = "leaveby.\(stop.key)"
        guard defaults.string(forKey: "maps.reminded") != id else { return }
        guard TapIn.shared.state != .away else { return }
        defaults.set(id, forKey: "maps.reminded")
        let title = lead > 60
            ? "Leave by \(leaveAt.formatted(date: .omitted, time: .shortened)) for \(stop.title)"
            : "Time to leave for \(stop.title)"
        let body = "\(line). It starts at \(stop.start.formatted(date: .omitted, time: .shortened)) at \(stop.placeName)."
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }
}

// MARK: - Today panel

/// "Leave by" on Today: when to leave for your next event with a place. Shows only when there is one.
struct TodayLeaveByPanel: View {
    @ObservedObject private var leave = LeaveBy.shared

    var body: some View {
        if leave.showOnToday, let stop = leave.stop {
            if leave.isOn {
                LeaveByCard(stop: stop)
            } else {
                Panel("Leave by") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(stop.title) at \(stop.start.formatted(date: .omitted, time: .shortened)) is at \(stop.placeName). Life Dashboard can work out the travel time and tell you when to leave.")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("This uses Apple Maps: the event's place and where the trip starts (home, or your iPhone when you're out) go to Apple to plan the route.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 12) {
                            Button("Turn on") { leave.isOn = true }
                            Button("Not now") { leave.showOnToday = false }
                                .buttonStyle(.link)
                                .help("You can switch it on in Settings, General, Maps.")
                        }
                    }
                }
            }
        }
    }
}

private struct LeaveByCard: View {
    @ObservedObject private var leave = LeaveBy.shared
    var stop: LeaveBy.Stop

    var body: some View {
        Panel("Leave by") {
            Picker("Travel by", selection: $leave.travel) {
                ForEach(LeaveBy.Travel.allCases) { mode in
                    Image(systemName: mode.symbol)
                        .help(mode.name)
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("How you're getting there")
        } content: {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: 12) {
                    headline(now: context.date)
                    eventRow
                    footer
                }
            }
        }
    }

    @ViewBuilder
    private func headline(now: Date) -> some View {
        if let leaveAt = leave.leaveAt, let trip = leave.trip {
            let minutes = Int((leaveAt.timeIntervalSince(now) / 60).rounded(.down))
            HStack(alignment: .lastTextBaseline, spacing: 10) {
                Text(leaveAt.formatted(date: .omitted, time: .shortened))
                    .font(.stat(34))
                    .foregroundStyle(minutes < 0 ? Theme.warn : (minutes <= 10 ? Theme.ember : Color.primary))
                Text(countdown(minutes: minutes, now: now, travel: trip.travel))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(minutes < 0 ? Theme.warn : Color.secondary)
                Spacer(minLength: 0)
            }
        } else if leave.atDestination {
            Label("It's right here, no need to go anywhere.", systemImage: "house.fill")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else if let problem = leave.problem {
            Text(problem)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Working out the trip…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var eventRow: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(stop.color)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(stop.title)
                    .lineLimit(2)
                Text("\(dayWord)\(stop.start.formatted(date: .omitted, time: .shortened)) · \(stop.placeName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var footer: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let line = leave.tripLine {
                Label(line + (leave.spareMinutes > 0 ? ", \(leave.spareMinutes) min spare" : ""),
                      systemImage: leave.travel.symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("Directions") { leave.openDirections() }
                .buttonStyle(.link)
                .help("Open the route in Apple Maps")
        }
    }

    /// "Tomorrow " when the event isn't today.
    private var dayWord: String {
        Calendar.current.isDateInToday(stop.start) ? "" : "Tomorrow "
    }

    private func countdown(minutes: Int, now: Date, travel: TimeInterval) -> String {
        if minutes < 0 {
            let late = Int((now.addingTimeInterval(travel).timeIntervalSince(stop.start) / 60).rounded(.up))
            return late > 0 ? "Leave now, about \(late) min late" : "Leave now"
        }
        if minutes == 0 { return "Leave now" }
        if minutes < 60 { return "in \(minutes) min" }
        return "in \(minutes / 60) h \(minutes % 60) min"
    }
}

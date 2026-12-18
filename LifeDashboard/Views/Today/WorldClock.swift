import SwiftUI

// MARK: - Clocks

/// World clocks and countdowns for the Today screen. The places and countdowns are Mac-only settings in
/// UserDefaults (clock.places, clock.countdowns, clock.today). Nothing goes online: the times come from
/// macOS's own time zone list.
@MainActor
final class WorldClocks: ObservableObject {
    static let shared = WorldClocks()

    /// One city on the clock.
    struct Place: Codable, Identifiable, Hashable {
        var id = UUID()
        var name: String
        /// A time zone identifier, like "Europe/London".
        var zone: String

        var timeZone: TimeZone { TimeZone(identifier: zone) ?? .current }
    }

    /// Counting down to a day or a moment.
    struct Countdown: Codable, Identifiable, Hashable {
        var id = UUID()
        var title: String
        var date: Date
        /// True when only the day matters ("in 12 days", never hours).
        var allDay: Bool
    }

    /// A city Joey can pick when adding a clock.
    struct Choice: Identifiable, Hashable {
        var id: String { name + "|" + zone }
        var name: String
        var region: String
        var zone: String
    }

    @Published var places: [Place] {
        didSet { save(places, key: "clock.places") }
    }
    @Published var countdowns: [Countdown] {
        didSet { save(countdowns, key: "clock.countdowns") }
    }
    /// Show the Clocks panel on the Today screen. Switch: Settings, General, Clocks, or the panel's own "Not now".
    @Published var showOnToday: Bool {
        didSet { UserDefaults.standard.set(showOnToday, forKey: "clock.today") }
    }

    private init() {
        places = Self.load([Place].self, key: "clock.places") ?? []
        countdowns = Self.load([Countdown].self, key: "clock.countdowns") ?? []
        showOnToday = UserDefaults.standard.object(forKey: "clock.today") as? Bool ?? true
    }

    // MARK: Changing the lists

    func add(_ choice: Choice) {
        guard !places.contains(where: { $0.zone == choice.zone && $0.name == choice.name }) else { return }
        places.append(Place(name: choice.name, zone: choice.zone))
    }

    func remove(_ place: Place) {
        places.removeAll { $0.id == place.id }
    }

    func move(_ place: Place, by step: Int) {
        guard let from = places.firstIndex(of: place) else { return }
        let to = from + step
        guard places.indices.contains(to) else { return }
        places.swapAt(from, to)
    }

    func add(countdown title: String, date: Date, allDay: Bool) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let when = allDay ? Day.start(date) : date
        countdowns.append(Countdown(title: clean, date: when, allDay: allDay))
        countdowns.sort { $0.date < $1.date }
    }

    func remove(_ countdown: Countdown) {
        countdowns.removeAll { $0.id == countdown.id }
    }

    /// Countdowns still to come, plus ones that finished in the last day (so "Today!" stays up all day).
    func visibleCountdowns(at now: Date) -> [Countdown] {
        let cutoff = Day.start(now)
        return countdowns
            .filter { $0.allDay ? $0.date >= cutoff : $0.date >= now.addingTimeInterval(-86_400) }
            .sorted { $0.date < $1.date }
    }

    /// Countdowns that are over, kept until Joey removes them (shown in a "Done" menu).
    func finishedCountdowns(at now: Date) -> [Countdown] {
        let shown = Set(visibleCountdowns(at: now).map(\.id))
        return countdowns.filter { !shown.contains($0.id) }
    }

    // MARK: Words for the panel

    /// "Today, 9 h behind" or "Tomorrow, 2 h ahead".
    static func relation(of zone: TimeZone, at now: Date) -> String {
        let here = dayNumber(now, in: .current)
        let there = dayNumber(now, in: zone)
        let day = there > here ? "Tomorrow" : there < here ? "Yesterday" : "Today"
        let seconds = zone.secondsFromGMT(for: now) - TimeZone.current.secondsFromGMT(for: now)
        if seconds == 0 { return "\(day), same time" }
        let minutes = abs(seconds) / 60
        let hours = minutes / 60
        let rest = minutes % 60
        var gap = "\(hours) h"
        if rest != 0 { gap = hours == 0 ? "\(rest) min" : "\(hours) h \(rest) min" }
        return "\(day), \(gap) \(seconds > 0 ? "ahead" : "behind")"
    }

    /// The hour of the day in that place (0 to 23).
    static func hour(in zone: TimeZone, at now: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.component(.hour, from: now)
    }

    /// The time in that place, in the Mac's own 12 or 24 hour style.
    static func time(in zone: TimeZone, at now: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return now.formatted(style)
    }

    /// A big number and a small word for a countdown: ("12", "days"), ("3:20", "h left"), ("Today", "").
    static func remaining(_ countdown: Countdown, at now: Date) -> (big: String, small: String) {
        if countdown.allDay {
            let days = Day.calendar.dateComponents([.day], from: Day.start(now), to: Day.start(countdown.date)).day ?? 0
            switch days {
            case ..<0: return ("Done", "")
            case 0: return ("Today", "")
            case 1: return ("1", "day")
            default: return ("\(days)", "days")
            }
        }
        let seconds = countdown.date.timeIntervalSince(now)
        if seconds <= 0 {
            return seconds > -3_600 ? ("Now", "") : ("Done", "")
        }
        let days = Day.calendar.dateComponents([.day], from: Day.start(now), to: Day.start(countdown.date)).day ?? 0
        if seconds >= 2 * 86_400 {
            return ("\(days)", "days")
        }
        let minutes = Int(seconds / 60) + 1
        if minutes < 60 { return ("\(minutes)", "min") }
        return (String(format: "%d:%02d", minutes / 60, minutes % 60), "h left")
    }

    /// The countdown's date in words ("Saturday 20 December" or "Fri 21 Nov, 6:30 pm").
    static func when(_ countdown: Countdown) -> String {
        if countdown.allDay {
            return countdown.date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
        return countdown.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }

    // MARK: Finding cities

    /// Every place macOS knows a time zone for, plus well-known cities that share another city's zone.
    static let allChoices: [Choice] = {
        var list: [Choice] = TimeZone.knownTimeZoneIdentifiers.compactMap { identifier in
            let parts = identifier.split(separator: "/")
            guard parts.count >= 2, let last = parts.last else { return nil }
            let region = String(parts[0])
            guard !["Etc", "SystemV", "US", "Canada", "Brazil", "Chile", "Mexico"].contains(region) else { return nil }
            return Choice(name: last.replacingOccurrences(of: "_", with: " "), region: region, zone: identifier)
        }
        let extras: [(String, String)] = [
            ("San Francisco", "America/Los_Angeles"), ("Seattle", "America/Los_Angeles"), ("Las Vegas", "America/Los_Angeles"),
            ("Washington DC", "America/New_York"), ("Boston", "America/New_York"), ("Miami", "America/New_York"),
            ("Atlanta", "America/New_York"), ("Austin", "America/Chicago"), ("Dallas", "America/Chicago"),
            ("Houston", "America/Chicago"), ("Beijing", "Asia/Shanghai"), ("Delhi", "Asia/Kolkata"),
            ("Mumbai", "Asia/Kolkata"), ("Bangalore", "Asia/Kolkata"), ("Tel Aviv", "Asia/Jerusalem"),
            ("Bali", "Asia/Makassar"), ("Cape Town", "Africa/Johannesburg"), ("Barcelona", "Europe/Madrid"),
            ("Munich", "Europe/Berlin"), ("Milan", "Europe/Rome"), ("Edinburgh", "Europe/London"),
            ("Manchester", "Europe/London"), ("Gold Coast", "Australia/Brisbane"), ("Canberra", "Australia/Sydney"),
            ("Wellington", "Pacific/Auckland"), ("Queenstown", "Pacific/Auckland"), ("Kyoto", "Asia/Tokyo"),
            ("Osaka", "Asia/Tokyo"), ("Hanoi", "Asia/Bangkok"), ("Phuket", "Asia/Bangkok"), ("UTC", "UTC")
        ]
        for (name, zone) in extras where TimeZone(identifier: zone) != nil {
            let region = zone.split(separator: "/").first.map(String.init) ?? "World"
            list.append(Choice(name: name, region: zone == "UTC" ? "World" : region, zone: zone))
        }
        return list.sorted { $0.name < $1.name }
    }()

    /// Cities whose name (or region) matches what Joey typed, best matches first.
    static func search(_ text: String) -> [Choice] {
        let query = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return [] }
        let starts = allChoices.filter { $0.name.lowercased().hasPrefix(query) }
        let contains = allChoices.filter {
            !$0.name.lowercased().hasPrefix(query)
                && ($0.name.lowercased().contains(query) || $0.region.lowercased().hasPrefix(query))
        }
        return Array((starts + contains).prefix(8))
    }

    /// One-click suggestions for an empty panel.
    static let suggestions: [Choice] = [
        Choice(name: "London", region: "Europe", zone: "Europe/London"),
        Choice(name: "New York", region: "America", zone: "America/New_York"),
        Choice(name: "Los Angeles", region: "America", zone: "America/Los_Angeles"),
        Choice(name: "Tokyo", region: "Asia", zone: "Asia/Tokyo")
    ]

    // MARK: Saving

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func dayNumber(_ date: Date, in zone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }
}

// MARK: - Today panel

struct TodayClockPanel: View {
    @ObservedObject private var clocks = WorldClocks.shared
    @State private var adding = false

    var body: some View {
        if clocks.showOnToday {
            Panel("Clocks") {
                HStack(spacing: 10) {
                    let finished = clocks.finishedCountdowns(at: Date())
                    if !finished.isEmpty {
                        Menu {
                            ForEach(finished) { countdown in
                                Button("Remove \(countdown.title)") { clocks.remove(countdown) }
                            }
                        } label: {
                            Image(systemName: "checkmark.circle")
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .foregroundStyle(.secondary)
                        .help("Countdowns that are over")
                    }
                    Button { adding.toggle() } label: { Image(systemName: "plus") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Add a city or a countdown")
                        .popover(isPresented: $adding, arrowEdge: .bottom) {
                            AddClockPopover(isPresented: $adding)
                        }
                }
            } content: {
                TimelineView(.everyMinute) { context in
                    content(at: context.date)
                }
            }
        }
    }

    @ViewBuilder
    private func content(at now: Date) -> some View {
        let upcoming = clocks.visibleCountdowns(at: now)
        if clocks.places.isEmpty && upcoming.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("See the time in other cities, and count down to the days you're waiting for.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    ForEach(WorldClocks.suggestions) { choice in
                        Button(choice.name) { clocks.add(choice) }
                            .controlSize(.small)
                    }
                }
                HStack(spacing: 12) {
                    Button("Add a countdown…") { adding = true }
                        .buttonStyle(.link)
                    Button("Not now") { clocks.showOnToday = false }
                        .buttonStyle(.link)
                        .help("You can switch it back on in Settings, General.")
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(clocks.places.enumerated()), id: \.element.id) { index, place in
                    if index > 0 { Divider().opacity(0.5) }
                    ClockRow(place: place, now: now)
                }
                if !clocks.places.isEmpty && !upcoming.isEmpty {
                    Divider().padding(.vertical, 4)
                }
                ForEach(Array(upcoming.enumerated()), id: \.element.id) { index, countdown in
                    if index > 0 { Divider().opacity(0.5) }
                    CountdownRow(countdown: countdown, now: now)
                }
            }
        }
    }
}

private struct ClockRow: View {
    @ObservedObject private var clocks = WorldClocks.shared
    var place: WorldClocks.Place
    var now: Date

    var body: some View {
        let zone = place.timeZone
        let hour = WorldClocks.hour(in: zone, at: now)
        let daytime = (7..<19).contains(hour)
        let awake = (8..<22).contains(hour)
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: daytime ? "sun.max.fill" : "moon.stars.fill")
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 15))
                .foregroundStyle(daytime ? Theme.ember : Theme.seriesA)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(place.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(WorldClocks.relation(of: zone, at: now))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(WorldClocks.time(in: zone, at: now))
                .font(.stat(22))
                .foregroundStyle(awake ? Color.primary : Color.secondary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .help(awake ? "\(place.name): a good time to call" : "\(place.name): probably asleep")
        .contextMenu {
            Button("Move up") { clocks.move(place, by: -1) }
                .disabled(clocks.places.first == place)
            Button("Move down") { clocks.move(place, by: 1) }
                .disabled(clocks.places.last == place)
            Divider()
            Button("Remove \(place.name)") { clocks.remove(place) }
        }
    }
}

private struct CountdownRow: View {
    @ObservedObject private var clocks = WorldClocks.shared
    var countdown: WorldClocks.Countdown
    var now: Date

    var body: some View {
        let left = WorldClocks.remaining(countdown, at: now)
        let arrived = left.small.isEmpty
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: arrived ? "party.popper.fill" : "hourglass")
                .font(.system(size: 15))
                .foregroundStyle(arrived ? Theme.good : Theme.ember)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(countdown.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(WorldClocks.when(countdown))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(left.big)
                    .font(.stat(22))
                    .foregroundStyle(arrived ? Theme.good : Color.primary)
                if !left.small.isEmpty {
                    Text(left.small)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Remove \(countdown.title)") { clocks.remove(countdown) }
        }
    }
}

// MARK: - Adding

private struct AddClockPopover: View {
    @ObservedObject private var clocks = WorldClocks.shared
    @Binding var isPresented: Bool

    enum Kind: String, CaseIterable, Identifiable {
        case city = "City"
        case countdown = "Countdown"
        var id: String { rawValue }
    }

    @State private var kind: Kind = .city
    @State private var search = ""
    @State private var title = ""
    @State private var date = Day.adding(7, to: Day.start())
    @State private var allDay = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $kind) {
                ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch kind {
            case .city: cityForm
            case .countdown: countdownForm
            }
        }
        .padding(16)
        .frame(width: 320)
    }

    private var cityForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("City, like London or Tokyo", text: $search)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if let first = WorldClocks.search(search).first { pick(first) }
                }
            let matches = WorldClocks.search(search)
            if search.trimmingCharacters(in: .whitespaces).isEmpty {
                Text("Times come from this Mac's own time zones; nothing goes online.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if matches.isEmpty {
                Text("No city by that name. Try the nearest big city.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 2) {
                    ForEach(matches) { choice in
                        Button { pick(choice) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(choice.name)
                                    Text(choice.region.replacingOccurrences(of: "_", with: " "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(WorldClocks.time(in: TimeZone(identifier: choice.zone) ?? .current, at: Date()))
                                    .font(.stat(13, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var countdownForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("What are you counting down to?", text: $title)
                .textFieldStyle(.roundedBorder)
            Toggle("Whole day", isOn: $allDay)
            if allDay {
                DatePicker("Day", selection: $date, in: Day.start()..., displayedComponents: .date)
            } else {
                DatePicker("When", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
            }
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }
                Button("Add") {
                    clocks.add(countdown: title, date: date, allDay: allDay)
                    title = ""
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func pick(_ choice: WorldClocks.Choice) {
        clocks.add(choice)
        search = ""
        isPresented = false
    }
}

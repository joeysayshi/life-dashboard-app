import SwiftUI
import Charts
import Combine

/// Time at your desk: how long you were home (tapped in) and away each day, worked out from
/// Tap In's own home/away state and shown on the Review screen.
///
/// Once a minute it adds the time since the last check to whichever state Tap In was in, and
/// it checks again the moment you tap in or out, so the split lands on the right minute.
/// A gap of more than three minutes (the Mac asleep, switched off, or Life Dashboard closed)
/// isn't counted as either, so a night with the Mac asleep doesn't show up as time at home.
/// Only Tap In's state is read; its lock, checks and alerts are never touched.
/// Kept on this Mac only, in ~/Library/Application Support/LifeDashboard/desk-time.json (0600).
@MainActor
final class DeskTime: ObservableObject {
    static let shared = DeskTime()

    /// UserDefaults: keep recording and show it on the Review screen (on by default).
    static let onKey = "deskTime.on"

    /// One day's totals, in seconds, plus when you first tapped in and last left that day.
    struct DayTotals: Codable, Equatable {
        var home: Double = 0
        var away: Double = 0
        var firstIn: Date? = nil
        var lastOut: Date? = nil
    }

    private struct Saved: Codable {
        var days: [String: DayTotals] = [:]
        var started: Date? = nil
    }

    /// Totals by Day.key ("yyyy-MM-dd").
    @Published private(set) var days: [String: DayTotals] = [:]
    /// When recording first began, for "Recorded since…".
    @Published private(set) var started: Date? = nil
    @Published var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: Self.onKey)
            // Starting again: don't count the time it was switched off.
            lastCheck = nil
            if isOn { check(now: TapIn.shared.state) }
        }
    }

    /// Longest gap between two checks that still counts as continuous time.
    private let longestGap: TimeInterval = 180
    /// Days of history kept.
    private let keepDays = 400

    private var lastCheck: Date? = nil
    private var lastState: TapIn.State? = nil
    private var timer: Timer?
    private var watching: AnyCancellable?
    private var unsaved = 0
    private let fileURL: URL

    private init() {
        let defaults = UserDefaults.standard
        isOn = defaults.object(forKey: Self.onKey) == nil ? true : defaults.bool(forKey: Self.onKey)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent("LifeDashboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("desk-time.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let raw = try? Data(contentsOf: fileURL), let saved = try? decoder.decode(Saved.self, from: raw) {
            days = saved.days
            started = saved.started
        }

        // Checks the moment you tap in or out. The new state arrives before Tap In stores it,
        // so the time up to now still goes to the old state.
        watching = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] state in
                Task { @MainActor in self?.check(now: state) }
            }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check(now: TapIn.shared.state) }
        }
        // Saves what's counted when the app quits.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.check(now: TapIn.shared.state)
                self?.save()
            }
        }
        check(now: TapIn.shared.state)
    }

    /// Adds the time since the last check to the state Tap In was in, then remembers the state now.
    func check(now state: TapIn.State) {
        let now = Date()
        // Only counted while Tap In is on: with it off, "home" means nothing.
        let counting = isOn && TapIn.shared.isOn
        if counting, let lastCheck, let lastState {
            let gap = now.timeIntervalSince(lastCheck)
            if gap > 0, gap <= longestGap {
                add(lastState, from: lastCheck, to: now)
            }
        }
        if counting {
            if started == nil { started = now; unsaved += 1 }
            // Arrivals and departures, for "In at… · out at…".
            if lastState != nil, lastState != state {
                let key = Day.key(now)
                var day = days[key] ?? DayTotals()
                if state == .home, day.firstIn == nil { day.firstIn = now }
                if state == .away { day.lastOut = now }
                days[key] = day
                unsaved += 5
            }
        }
        lastCheck = counting ? now : nil
        lastState = counting ? state : nil
        // Writes about every five minutes, and straight away after a tap in or out.
        if unsaved >= 5 { save() }
    }

    /// Splits a stretch of time at midnight so each day gets its own share.
    private func add(_ state: TapIn.State, from start: Date, to end: Date) {
        var from = start
        while from < end {
            let nextMidnight = Day.adding(1, to: Day.start(from))
            let until = min(end, nextMidnight)
            let key = Day.key(from)
            var day = days[key] ?? DayTotals()
            let seconds = until.timeIntervalSince(from)
            if state == .home {
                day.home += seconds
            } else {
                day.away += seconds
            }
            days[key] = day
            from = until
        }
        unsaved += 1
    }

    private func save() {
        unsaved = 0
        // Drops days older than the history we keep.
        let oldest = Day.key(Day.adding(-keepDays, to: Date()))
        days = days.filter { $0.key >= oldest }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let raw = try? encoder.encode(Saved(days: days, started: started)) else { return }
        try? raw.write(to: fileURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    /// One day's totals (empty if nothing was recorded).
    func totals(on date: Date) -> DayTotals {
        days[Day.key(date)] ?? DayTotals()
    }

    /// Average seconds at home and away over the days in `dates` that have anything recorded.
    func averages(_ dates: [Date]) -> (home: Double, away: Double, days: Int)? {
        let recorded = dates.map { totals(on: $0) }.filter { $0.home + $0.away >= 60 }
        guard !recorded.isEmpty else { return nil }
        let count = Double(recorded.count)
        return (recorded.reduce(0) { $0 + $1.home } / count,
                recorded.reduce(0) { $0 + $1.away } / count,
                recorded.count)
    }

    /// "6 h 20 min", "45 min", "0 min".
    static func text(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}

// MARK: - Review screen

/// The Review screen's "Time at your desk" panel: a bar per day, home in the accent colour and
/// away in grey, with a hover readout of that day's split and when you came in and left.
struct DeskTimePanel: View {
    var days: [Date]
    @ObservedObject private var desk = DeskTime.shared
    @ObservedObject private var tapIn = TapIn.shared
    @State private var hovered: Date? = nil

    private struct Point: Identifiable {
        var date: Date
        var hours: Double
        var kind: String
        var id: String { "\(kind)-\(date.timeIntervalSince1970)" }
    }

    private var points: [Point] {
        var result: [Point] = []
        for date in days {
            let day = desk.totals(on: date)
            guard day.home + day.away >= 60 else { continue }
            result.append(Point(date: date, hours: day.home / 3600, kind: "Home"))
            result.append(Point(date: date, hours: day.away / 3600, kind: "Away"))
        }
        return result
    }

    private var xDomain: ClosedRange<Date> {
        let first = days.first ?? Day.start(Date())
        let last = days.last ?? first
        return first...Day.adding(1, to: last)
    }

    private func readout(_ date: Date?) -> String {
        guard let date else {
            guard let average = desk.averages(days) else { return "Home and away, per day" }
            return "\(DeskTime.text(average.home)) home a day on average"
        }
        let day = desk.totals(on: date)
        var words = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + ": "
        if day.home + day.away < 60 { return words + "nothing recorded" }
        words += "home \(DeskTime.text(day.home)), away \(DeskTime.text(day.away))"
        return words
    }

    private func comings(_ date: Date?) -> String? {
        let day = desk.totals(on: date ?? Date())
        var parts: [String] = []
        if let firstIn = day.firstIn { parts.append("Tapped in at \(firstIn.formatted(date: .omitted, time: .shortened))") }
        if let lastOut = day.lastOut { parts.append("last left at \(lastOut.formatted(date: .omitted, time: .shortened))") }
        guard !parts.isEmpty else { return nil }
        return (date == nil ? "Today: " : "") + parts.joined(separator: ", ")
    }

    var body: some View {
        let points = self.points
        let picked = hovered.map { Day.start($0) }
        Panel("Time at your desk") {
            Text(readout(picked))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                if !desk.isOn {
                    Text("Switched off. Switch it on to record how long you're home and away each day.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 170, alignment: .center)
                        .multilineTextAlignment(.center)
                } else if points.isEmpty {
                    Text(tapIn.isOn
                         ? "Recording from Tap In. Your first day shows here soon."
                         : "Switch on Tap In to record how long you're home and away each day.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 170, alignment: .center)
                        .multilineTextAlignment(.center)
                } else {
                    Chart {
                        ForEach(points) { point in
                            BarMark(
                                x: .value("Day", point.date, unit: .day),
                                y: .value("Hours", point.hours),
                                width: .ratio(0.62)
                            )
                            .foregroundStyle(by: .value("Where", point.kind))
                            .opacity(picked == nil || Day.isSameDay(point.date, picked ?? point.date) ? 1 : 0.45)
                        }
                    }
                    .chartForegroundStyleScale(["Home": Theme.accent, "Away": Color.secondary.opacity(0.35)])
                    .chartLegend(position: .bottom, alignment: .leading, spacing: 6)
                    .chartXScale(domain: xDomain)
                    .chartXSelection(value: $hovered)
                    .chartYScale(domain: 0...24)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                            AxisTick()
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading, values: [0, 6, 12, 18, 24]) { value in
                            AxisGridLine()
                            AxisValueLabel {
                                if let number = value.as(Double.self) { Text("\(Int(number)) h") }
                            }
                        }
                    }
                    .frame(height: 170)
                    .accessibilityLabel("Hours home and away per day")
                }

                HStack(spacing: 8) {
                    Text(footer(picked))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Toggle("Record", isOn: $desk.isOn)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.caption)
                        .help("Records how long Tap In has you home and away, on this Mac only.")
                }
            }
        }
        .onAppear { desk.check(now: tapIn.state) }
    }

    private func footer(_ picked: Date?) -> String {
        if let line = comings(picked) { return line }
        if let started = desk.started {
            return "From Tap In, on this Mac only. Since \(started.formatted(.dateTime.day().month(.abbreviated)))."
        }
        return "From Tap In, on this Mac only."
    }
}

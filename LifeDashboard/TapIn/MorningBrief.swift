import SwiftUI

// MARK: - The first tap of the day

/// The first time you tap in each day, the welcome screen shows a short brief instead of the
/// usual line under the greeting: today's weather, what's first on the calendar, and the tasks
/// and reminders due. Every later tap that day gets the usual welcome.
/// Mac-only settings in UserDefaults (welcome.brief, welcome.briefMorningOnly; the day it was
/// last shown in welcome.briefDay). Everything comes from what Life Dashboard already has on
/// this Mac, so nothing new goes online.
@MainActor
final class MorningBrief: ObservableObject {
    static let shared = MorningBrief()

    private enum Key {
        static let on = "welcome.brief"
        static let morningOnly = "welcome.briefMorningOnly"
        static let day = "welcome.briefDay"
    }

    /// Show the brief on the first tap of the day (on by default).
    @Published var isOn: Bool {
        didSet { UserDefaults.standard.set(isOn, forKey: Key.on) }
    }
    /// Only when that first tap is before noon; a first tap in the afternoon gets the usual welcome.
    @Published var morningOnly: Bool {
        didSet { UserDefaults.standard.set(morningOnly, forKey: Key.morningOnly) }
    }

    /// Set by "Preview brief", so the next welcome shows it once without using up today's.
    private var previewNext = false

    private init() {
        let defaults = UserDefaults.standard
        isOn = defaults.object(forKey: Key.on) as? Bool ?? true
        morningOnly = defaults.bool(forKey: Key.morningOnly)
    }

    /// The day the brief was last shown, if any.
    var lastShownDay: String? { UserDefaults.standard.string(forKey: Key.day) }

    /// Called once when the welcome screen opens. True when this is the first real tap in today
    /// (and the brief is on); it then counts as shown, so the next tap gets the usual welcome.
    /// awayFor is nil for previews and the tour, which never use up the day's brief.
    func claim(awayFor: TimeInterval?, now: Date = Date()) -> Bool {
        if previewNext {
            previewNext = false
            return true
        }
        guard isOn, awayFor != nil else { return false }
        let today = Day.key(now)
        guard lastShownDay != today else { return false }
        if morningOnly, Calendar.current.component(.hour, from: now) >= 12 { return false }
        UserDefaults.standard.set(today, forKey: Key.day)
        return true
    }

    /// Shows the welcome screen with the brief now, without counting as today's.
    func preview() {
        previewNext = true
        WelcomeWindow.shared.show(awayFor: nil)
    }

    /// "Good morning, Joey" and friends, for the greeting while the brief shows.
    static func greeting(name: String, at date: Date = Date()) -> String {
        switch GreetingTime.of(date) {
        case .morning: return "Good morning, \(name)"
        case .afternoon: return "Good afternoon, \(name)"
        case .evening: return "Good evening, \(name)"
        default: return "Hello, \(name)"
        }
    }

    /// A few words for the settings panel.
    var status: String {
        guard isOn else { return "Off: every tap in gets the usual welcome." }
        if lastShownDay == Day.key() {
            return "Already shown today. Tomorrow's first tap in shows it again."
        }
        return morningOnly
            ? "Your first tap in today, if it's before noon, shows it."
            : "Your first tap in today shows it."
    }
}

// MARK: - The brief on the welcome screen

/// Three cards side by side: the weather, what's first on the calendar, and what's due.
/// Each card opens its screen; tasks can be ticked off right there.
struct WelcomeMorningBrief: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var weather: WeatherService
    @EnvironmentObject var calendar: CalendarService
    /// Closes the welcome screen (used when a card opens a screen).
    let close: () -> Void

    /// Fixed when the welcome opens, like the habits block, so ticks land on the day shown.
    @State private var now = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(GreetingTime.of(now) == .morning ? "Your morning" : "Your day")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text(now, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            HStack(alignment: .top, spacing: 16) {
                weatherCard
                calendarCard
                tasksCard
            }
            // "Friday: your usual skip day for Gym", when that's switched on (TapIn/MorningBriefSkipDay.swift).
            MorningBriefSkipDayLine(today: now)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await weather.refreshIfNeeded() }
    }

    private func open(_ pane: Pane) {
        Router.shared.pane = pane
        close()
        TapIn.openMainWindow()
    }

    // MARK: Weather

    private var weatherCard: some View {
        BriefCard(title: "Weather", symbol: Pane.weather.symbol, help: "Open the full forecast") {
            open(.weather)
        } content: {
            if let snapshot = weather.snapshot {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: WeatherCode.symbol(snapshot.code, isDay: snapshot.isDay))
                        .symbolRenderingMode(.multicolor)
                        .font(.title)
                    Text("\(Int(snapshot.temperature.rounded()))°")
                        .font(.stat(30))
                    Text(WeatherCode.text(snapshot.code))
                        .font(.body.weight(.medium))
                        .lineLimit(2)
                }
                if let day = snapshot.today {
                    BriefLine(symbol: "thermometer.medium",
                              text: "High \(Int(day.high.rounded()))°, low \(Int(day.low.rounded()))°")
                    if let rain = day.rainChance, rain >= 20 {
                        BriefLine(symbol: "umbrella", text: "\(rain)% chance of rain",
                                  tint: rain >= 50 ? Theme.accent : nil)
                    } else {
                        BriefLine(symbol: "sun.max", text: "Little chance of rain")
                    }
                }
                if let sunset = snapshot.sunset, sunset > now {
                    BriefLine(symbol: "sunset", text: "Sunset at \(sunset.formatted(date: .omitted, time: .shortened))")
                }
            } else {
                BriefLine(symbol: "cloud", text: "No forecast yet. Set your place on the Weather screen.")
            }
        }
    }

    // MARK: Calendar

    private var calendarCard: some View {
        let today = calendar.events.filter { Day.isSameDay($0.start, now) || ($0.start < now && $0.end > now) }
        let timed = today.filter { !$0.isAllDay && $0.end > now }
        let allDay = today.filter(\.isAllDay)
        return BriefCard(title: "First up", symbol: Pane.calendar.symbol, help: "Open Calendar") {
            open(.calendar)
        } content: {
            if calendar.eventAccess != .granted {
                BriefLine(symbol: "calendar.badge.exclamationmark",
                          text: "Calendar isn't connected. Turn it on from Today.")
            } else if let first = timed.first {
                VStack(alignment: .leading, spacing: 3) {
                    Text(first.title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                    Text(first.start <= now
                         ? "On now, until \(first.end.formatted(date: .omitted, time: .shortened))"
                         : "\(first.start.formatted(date: .omitted, time: .shortened)), \(Self.inWords(first.start.timeIntervalSince(now)))")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(first.color)
                }
                if !first.location.isEmpty {
                    BriefLine(symbol: "mappin.and.ellipse", text: first.location)
                }
                if timed.count > 1 {
                    BriefLine(symbol: "calendar", text: timed.count == 2 ? "1 more event today" : "\(timed.count - 1) more events today")
                }
                if !allDay.isEmpty {
                    BriefLine(symbol: "sun.horizon", text: allDay.count == 1 ? "All day: \(allDay[0].title)" : "\(allDay.count) all-day events")
                }
            } else {
                Text("A clear calendar")
                    .font(.title3.weight(.semibold))
                BriefLine(symbol: "checkmark.circle",
                          text: allDay.isEmpty ? "Nothing else on today." : (allDay.count == 1 ? "All day: \(allDay[0].title)" : "\(allDay.count) all-day events"))
            }
        }
    }

    /// "in 25 min", "in 2 h 10 min".
    static func inWords(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return "in \(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "in \(hours) h" : "in \(hours) h \(rest) min"
    }

    // MARK: Tasks

    private var tasksCard: some View {
        let due = store.data.tasks
            .filter { !$0.isDone && ($0.isOverdue || $0.isDueToday) }
            .sorted { a, b in
                if a.isPriority != b.isPriority { return a.isPriority }
                return (a.due ?? .distantFuture) < (b.due ?? .distantFuture)
            }
        // Tasks ticked off from here stay listed (crossed out) until the welcome closes.
        let ticked = store.data.tasks.filter { task in
            guard let done = task.completedAt else { return false }
            return done >= now && (task.due.map { Day.start($0) <= Day.start(now) } ?? false)
        }
        let overdue = due.filter(\.isOverdue).count
        let reminders = calendar.reminders.filter { reminder in
            guard let date = reminder.due else { return false }
            return Day.start(date) <= Day.start(now)
        }
        let shown = Array((due + ticked).prefix(4))
        return BriefCard(title: "Due today", symbol: Pane.tasks.symbol, help: "Open Tasks") {
            open(.tasks)
        } content: {
            if due.isEmpty && ticked.isEmpty {
                Text("Nothing due")
                    .font(.title3.weight(.semibold))
            } else {
                Text(due.isEmpty ? "All done" : (due.count == 1 ? "1 task" : "\(due.count) tasks"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(due.isEmpty ? Theme.good : Color.primary)
                    .contentTransition(.numericText())
                if overdue > 0 {
                    Text("\(overdue) overdue")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Theme.warn)
                }
                ForEach(shown) { task in
                    BriefTaskRow(task: task) {
                        withAnimation(.spring(duration: 0.3)) { store.toggleTask(task.id) }
                    }
                }
                if due.count + ticked.count > shown.count {
                    Text("And \(due.count + ticked.count - shown.count) more")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            if !reminders.isEmpty {
                BriefLine(symbol: Pane.reminders.symbol,
                          text: reminders.count == 1 ? "Reminder: \(reminders[0].title)" : "\(reminders.count) reminders due")
            }
        }
    }
}

// MARK: - Pieces

/// One of the brief's cards: a small header that opens its screen, then the content.
private struct BriefCard<Content: View>: View {
    let title: String
    let symbol: String
    let help: String
    let open: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: open) {
                HStack(spacing: 6) {
                    Label(title, systemImage: symbol)
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .opacity(hovering ? 1 : 0.4)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(help)
            content()
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.08 : 0.04))
        )
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
    }
}

/// A small line with a symbol, in secondary text.
private struct BriefLine: View {
    let symbol: String
    let text: String
    var tint: Color? = nil

    var body: some View {
        Label {
            Text(text).lineLimit(2)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(tint ?? Color.secondary)
                .frame(width: 18)
        }
        .font(.callout)
        .foregroundStyle(tint ?? Color.secondary)
    }
}

/// A task with a tick circle; the whole row ticks it off (or back on).
private struct BriefTaskRow: View {
    let task: TaskItem
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .strokeBorder(task.isDone ? Theme.good : Color.secondary.opacity(0.55), lineWidth: 1.5)
                    if task.isDone {
                        Circle().fill(Theme.good)
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Color.white)
                    }
                }
                .frame(width: 16, height: 16)
                Text(task.title)
                    .lineLimit(1)
                    .strikethrough(task.isDone, color: .secondary)
                    .foregroundStyle(task.isDone ? Color.secondary : (task.isOverdue ? Theme.warn : Color.primary))
                if task.isPriority && !task.isDone {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(Theme.ember)
                }
                Spacer(minLength: 0)
            }
            .font(.callout)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(task.isDone ? "Done. Click to undo." : "Click to tick off")
        .accessibilityLabel(task.isDone ? "\(task.title), done. Mark as not done" : "\(task.title). Mark as done")
    }
}

// MARK: - Settings (inside "Customise the welcome screen")

/// The brief's switches, shown in the welcome screen's settings panel.
struct MorningBriefSettings: View {
    @ObservedObject private var brief = MorningBrief.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("First tap of the day")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Toggle(isOn: $brief.isOn) {
                Label("Show a brief: weather, first event, what's due", systemImage: "sun.horizon")
            }
            Toggle(isOn: $brief.morningOnly) {
                Label("Only before noon", systemImage: "clock")
            }
            .disabled(!brief.isOn)
            // A nudge on a habit's usual skip day (TapIn/MorningBriefSkipDay.swift).
            MorningBriefSkipDaySettings()
            // Shift-T for its "Tick it" (TapIn/MorningBriefSkipDayKey.swift).
            MorningBriefSkipDayKeySettings()
            // Shift-X to hide it until tomorrow (TapIn/MorningBriefSkipDayHideKey.swift).
            MorningBriefSkipDayHideKeySettings()
            HStack(spacing: 10) {
                Text(brief.status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Preview brief") { brief.preview() }
                    .help("Show the welcome screen with the brief now (doesn't use up today's)")
            }
        }
    }
}

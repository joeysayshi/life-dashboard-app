import SwiftUI
import AppKit
import UserNotifications

/// The notification category for the weekly review, so the app's notification delegate
/// (HabitNudgeNotifications in HabitNudge.swift) can tell it apart and open Review on a click.
let weeklyReviewCategory = "weekly.review"

/// Weekly review: one card at the top of the Review screen with the week (Monday to Sunday) in one
/// place: focus time, habits kept, tasks finished and time at your desk, every day of the week side
/// by side, a few highlights, and how it compares with the same days of the week before.
/// On Sunday evening (the day and time can be changed) a Mac notification says the week is ready;
/// clicking it opens Review. It reads the same data as the rest of the Review screen (focus blocks,
/// habits, tasks, and DeskTime's record of Tap In); nothing goes online and Tap In is only read.
/// Mac-only settings in UserDefaults (weeklyReview.*).
@MainActor
final class WeeklyReview: ObservableObject {
    static let shared = WeeklyReview()

    private enum K {
        static let on = "weeklyReview.on"
        static let notify = "weeklyReview.notify"
        static let weekday = "weeklyReview.weekday"
        static let minutes = "weeklyReview.minutes"
        static let sound = "weeklyReview.sound"
        static let sentWeek = "weeklyReview.sentWeek"
        static let last = "weeklyReview.last"
    }

    /// Show the card on the Review screen.
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on) } }
    /// A Mac notification when the week is ready (Sunday evening by default).
    @Published var notify: Bool { didSet { defaults.set(notify, forKey: K.notify); if notify { askPermission() } } }
    /// Which day the notification comes, as a Calendar weekday (1 = Sunday … 7 = Saturday).
    @Published var weekday: Int { didSet { defaults.set(weekday, forKey: K.weekday) } }
    /// When it comes, in minutes after midnight (18:00 = 1080).
    @Published var minutes: Int { didSet { defaults.set(minutes, forKey: K.minutes) } }
    @Published var sound: Bool { didSet { defaults.set(sound, forKey: K.sound) } }
    /// What happened last time, for the card's footer.
    @Published private(set) var last: String?

    private let defaults = UserDefaults.standard
    private var timer: Timer?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            K.on: true, K.notify: true, K.weekday: 1, K.minutes: 18 * 60, K.sound: true,
        ])
        isOn = d.bool(forKey: K.on)
        notify = d.bool(forKey: K.notify)
        weekday = max(1, min(7, d.integer(forKey: K.weekday)))
        minutes = max(0, min(24 * 60 - 1, d.integer(forKey: K.minutes)))
        sound = d.bool(forKey: K.sound)
        last = d.string(forKey: K.last)

        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in WeeklyReview.shared.check() }
        }
        // Catches up straight after the Mac wakes, if review time passed while it slept (same evening only).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(25))
                WeeklyReview.shared.check()
            }
        }
    }

    private func askPermission() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    // MARK: Weeks

    /// Monday of the week that holds `date` (the review week always runs Monday to Sunday).
    nonisolated static func weekStart(_ date: Date = Date()) -> Date {
        let day = Day.start(date)
        let shift = (Day.weekday(day) + 5) % 7   // Sunday (1) → 6 days back, Monday (2) → 0
        return Day.adding(-shift, to: day)
    }

    /// On a Monday the new week is empty, so the card opens on last week instead.
    nonisolated static var opensOnLastWeek: Bool {
        Day.isSameDay(weekStart(), Date())
    }

    /// "16–22 Nov", or "30 Nov – 6 Dec" across two months.
    nonisolated static func rangeText(_ start: Date) -> String {
        let end = Day.adding(6, to: start)
        let cal = Calendar.current
        if cal.component(.month, from: start) == cal.component(.month, from: end) {
            return start.formatted(.dateTime.day()) + "–" + end.formatted(.dateTime.day().month(.abbreviated))
        }
        return start.formatted(.dateTime.day().month(.abbreviated)) + " – " + end.formatted(.dateTime.day().month(.abbreviated))
    }

    /// When the notification is due in the week that holds `date`.
    func reviewTime(inWeekOf date: Date = Date()) -> Date? {
        let day = Day.adding((weekday + 5) % 7, to: Self.weekStart(date))
        return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }

    /// The week has been "wrapped up": this week's review time has passed.
    var isWrappedUp: Bool {
        guard let time = reviewTime() else { return false }
        return Date() >= time
    }

    var reviewTimeOfDay: Date {
        get { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            minutes = (parts.hour ?? 18) * 60 + (parts.minute ?? 0)
        }
    }

    /// Calendar weekday numbers in Monday-first order, for the day picker.
    nonisolated static let mondayFirst = [2, 3, 4, 5, 6, 7, 1]

    // MARK: Numbers

    /// The week holding `date`. `dayLimit` counts only its first few days (to compare like with like).
    func summary(weekOf date: Date, dayLimit: Int? = nil) -> WeekSummary {
        let store = AppStore.shared
        let goal = FocusGoal.shared
        let desk = DeskTime.shared
        let start = Self.weekStart(date)
        let days = (0..<7).map { Day.adding($0, to: start) }
        let today = Day.start()
        var counted = days.filter { $0 <= today }.count
        if let dayLimit { counted = min(counted, dayLimit) }

        var s = WeekSummary(start: start, days: days, counted: counted)
        s.isCurrent = Day.isSameDay(start, Self.weekStart())
        s.goalIsOn = goal.isOn
        s.deskIsOn = desk.isOn && TapIn.shared.isOn

        var lines: [UUID: WeekSummary.HabitLine] = [:]
        for (i, day) in days.enumerated() where i < counted {
            // Today's focus includes the block running now.
            s.focusByDay[i] = goal.done(on: day)
            s.sessions += store.focusSessions(on: day).count
            let due = store.habits(scheduledOn: day)
            s.habitsDueByDay[i] = due.count
            s.habitsDoneByDay[i] = due.filter { $0.isDone(on: day) }.count
            for habit in due {
                var line = lines[habit.id] ?? WeekSummary.HabitLine(habit: habit)
                line.due += 1
                if habit.isDone(on: day) { line.done += 1 }
                lines[habit.id] = line
            }
            s.tasksByDay[i] = store.tasksCompleted(on: day)
            if s.deskIsOn {
                let totals = desk.totals(on: day)
                s.deskByDay[i] = totals.home
                s.awayTotal += totals.away
                if let firstIn = totals.firstIn { s.firstIns.append(firstIn) }
            }
            if goal.isOn, goal.isGoalDay(day) {
                s.goalDays += 1
                if goal.met(on: day) { s.goalMet += 1 }
            }
        }
        s.habits = lines.values.sorted { $0.rate == $1.rate ? $0.done > $1.done : $0.rate > $1.rate }
        return s
    }

    /// The same days of the week before, to compare with.
    func previous(_ week: WeekSummary) -> WeekSummary {
        summary(weekOf: Day.adding(-7, to: week.start), dayLimit: max(1, week.counted))
    }

    // MARK: Words

    /// A few short, true things about the week, with a symbol and colour each.
    func highlights(_ s: WeekSummary) -> [WeekSummary.Highlight] {
        var result: [WeekSummary.Highlight] = []
        let dayName: (Int) -> String = { s.days[$0].formatted(.dateTime.weekday(.wide)) }

        if let best = s.focusByDay.indices.filter({ $0 < s.counted }).max(by: { s.focusByDay[$0] < s.focusByDay[$1] }),
           s.focusByDay[best] > 0 {
            result.append(.init(symbol: "timer", color: Theme.accent,
                                text: "Best focus day: \(dayName(best)), \(FocusGoal.text(s.focusByDay[best]))"))
        }
        if s.goalIsOn, s.goalDays > 0 {
            let all = s.goalMet == s.goalDays
            result.append(.init(symbol: all ? "target" : "scope", color: all ? Theme.good : Theme.accent,
                                text: all ? "Focus goal reached every goal day (\(s.goalMet) of \(s.goalDays))"
                                          : "Focus goal reached on \(s.goalMet) of \(s.goalDays) goal days"))
        }
        if s.perfectDays > 0 {
            result.append(.init(symbol: "checkmark.seal.fill", color: Theme.good,
                                text: "Every habit done on \(s.perfectDays) \(s.perfectDays == 1 ? "day" : "days")"))
        }
        if let top = s.habits.first, top.done > 0 {
            result.append(.init(symbol: top.habit.symbol, color: top.habit.area.color,
                                text: "Strongest habit: \(top.habit.name), \(top.done) of \(top.due)"))
        }
        if let slipped = s.habits.filter({ $0.due >= 2 && $0.rate < 0.6 }).min(by: { $0.rate < $1.rate }),
           slipped.habit.id != s.habits.first?.habit.id {
            result.append(.init(symbol: "arrow.uturn.down", color: Theme.warn,
                                text: "Slipped: \(slipped.habit.name), \(slipped.done) of \(slipped.due)"))
        }
        if let busiest = s.tasksByDay.indices.filter({ $0 < s.counted }).max(by: { s.tasksByDay[$0] < s.tasksByDay[$1] }),
           s.tasksByDay[busiest] >= 2 {
            result.append(.init(symbol: "checklist", color: Theme.seriesA,
                                text: "Most tasks: \(dayName(busiest)), \(s.tasksByDay[busiest]) finished"))
        }
        if let usual = s.usualFirstIn {
            result.append(.init(symbol: "door.left.hand.open", color: Theme.seriesB,
                                text: "Usually tapped in by \(usual.formatted(date: .omitted, time: .shortened))"))
        }
        return result
    }

    /// One sentence for the top of the card.
    func sentence(_ s: WeekSummary) -> String {
        var parts = ["\(FocusGoal.text(s.focus)) of focus"]
        if let rate = s.habitRate { parts.append("\(Int((rate * 100).rounded()))% of habits kept") }
        parts.append("\(s.tasks) \(s.tasks == 1 ? "task" : "tasks") finished")
        if s.hasDesk { parts.append("\(DeskTime.text(s.desk)) at your desk") }
        let joined = ListFormatter.localizedString(byJoining: parts)
        return joined.prefix(1).uppercased() + joined.dropFirst() + "."
    }

    /// The whole week as plain text (Copy as text, and the notification).
    func text(_ s: WeekSummary) -> String {
        var lines = ["Week of \(Self.rangeText(s.start))\(s.isCurrent && s.counted < 7 ? " (so far)" : "")"]
        lines.append("Focus: \(FocusGoal.text(s.focus)) in \(s.sessions) \(s.sessions == 1 ? "session" : "sessions")")
        if let rate = s.habitRate {
            lines.append("Habits: \(Int((rate * 100).rounded()))% kept (\(s.habitsDone) of \(s.habitsDue))")
        }
        lines.append("Tasks: \(s.tasks) finished")
        if let goalLine = WeeklyFocusGoal.textLine(s) { lines.append(goalLine) }
        if let areaLine = WeeklyFocusAreas.textLine(s, before: nil) { lines.append(areaLine) }
        if let goalsLine = WeeklyAreaGoals.textLine(s) { lines.append(goalsLine) }
        if let repeatLine = WeeklyOnRepeat.textLine(s) { lines.append(repeatLine) }
        if let breatheLine = WeeklyBreathe.textLine(s) { lines.append(breatheLine) }
        if s.hasDesk { lines.append("At your desk: \(DeskTime.text(s.desk)), away \(DeskTime.text(s.awayTotal))") }
        for h in highlights(s) { lines.append("• " + h.text) }
        return lines.joined(separator: "\n")
    }

    /// "1 h 10 min more than last week", for the tiles. Nil when there's nothing to compare.
    static func change(_ now: Double, _ before: Double, describe: (Double) -> String, steady: Double) -> (text: String, up: Bool?)? {
        let difference = now - before
        if abs(difference) < steady { return ("About the same as last week", nil) }
        return ("\(describe(abs(difference))) \(difference > 0 ? "more" : "less") than last week", difference > 0)
    }

    // MARK: The notification

    /// Runs every minute: sends the "week is ready" notification once its time has come.
    func check(now: Date = Date()) {
        // Saves the week to the Journal by itself, if that's switched on (Views/WeeklyJournal.swift).
        WeeklyJournal.shared.autoCheck(now: now)
        guard isOn, notify, let time = reviewTime(inWeekOf: now), now >= time else { return }
        // Only the same day: if the Mac was off all that evening, it waits for next week.
        guard Day.isSameDay(now, time) else { return }
        let key = Day.key(Self.weekStart(now))
        guard defaults.string(forKey: K.sentWeek) != key else { return }
        defaults.set(key, forKey: K.sentWeek)
        post(summary(weekOf: now), trial: false)
    }

    /// Shows the notification now with this week so far ("Try it").
    func tryIt() {
        post(summary(weekOf: Date()), trial: true)
    }

    private func post(_ s: WeekSummary, trial: Bool) {
        let before = previous(s)
        let content = UNMutableNotificationContent()
        content.title = "Your week: \(Self.rangeText(s.start))"
        var body = "Focus \(FocusGoal.text(s.focus))"
        if let change = Self.change(Double(s.focus), Double(before.focus), describe: { FocusGoal.text(Int($0)) }, steady: 15), change.up != nil {
            body += " (\(change.text))"
        }
        if let rate = s.habitRate { body += ". Habits \(Int((rate * 100).rounded()))%" }
        body += ". \(s.tasks) \(s.tasks == 1 ? "task" : "tasks") done"
        if s.hasDesk { body += ". At your desk \(DeskTime.text(s.desk))" }
        body += ". Click to see the week."
        content.body = body
        content.categoryIdentifier = weeklyReviewCategory
        if sound { content.sound = .default }
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
                await MainActor.run { WeeklyReview.shared.note("Couldn't show the notification: notifications for Life Dashboard are turned off in System Settings, Notifications.") }
                return
            }
            try? await center.add(UNNotificationRequest(identifier: "weekly.review", content: content, trigger: nil))
        }
        let when = Date().formatted(date: .omitted, time: .shortened)
        note(trial ? "Showed a test notification at \(when)."
                   : "Told you about the week of \(Self.rangeText(s.start)) at \(when) \(Date().formatted(.dateTime.weekday(.wide))).")
    }

    fileprivate func note(_ text: String) {
        last = text
        defaults.set(text, forKey: K.last)
    }

    /// Clicking the notification: opens the Review screen.
    func open() {
        Router.shared.pane = .review
        TapIn.openMainWindow()
    }

    /// One line for the footer: when the next notification comes.
    func nextDescription(now: Date = Date()) -> String {
        guard notify else { return "No notification: the card is here whenever you look." }
        let day = Calendar.current.weekdaySymbols[weekday - 1]
        let time = reviewTimeOfDay.formatted(date: .omitted, time: .shortened)
        if let due = reviewTime(inWeekOf: now), now >= due, Day.isSameDay(now, due),
           defaults.string(forKey: K.sentWeek) != Day.key(Self.weekStart(now)) {
            return "Any moment now"
        }
        if let due = reviewTime(inWeekOf: now), now < due {
            return Day.isSameDay(now, due) ? "Next: today at \(time)" : "Next: \(day) at \(time)"
        }
        return "Next: \(day) next week at \(time)"
    }
}

// MARK: - One week's numbers

struct WeekSummary {
    struct HabitLine: Identifiable {
        let habit: Habit
        var done = 0
        var due = 0
        var id: UUID { habit.id }
        var rate: Double { due == 0 ? 0 : Double(done) / Double(due) }
    }

    struct Highlight: Identifiable {
        var symbol: String
        var color: Color
        var text: String
        var id: String { text }
    }

    var start: Date
    /// All seven days, Monday first.
    var days: [Date]
    /// How many of them have started (7 for a past week).
    var counted: Int
    var isCurrent = false
    var goalIsOn = false
    var deskIsOn = false

    var focusByDay = [Int](repeating: 0, count: 7)
    var sessions = 0
    var habitsDoneByDay = [Int](repeating: 0, count: 7)
    var habitsDueByDay = [Int](repeating: 0, count: 7)
    var tasksByDay = [Int](repeating: 0, count: 7)
    /// Seconds at home (tapped in) each day.
    var deskByDay = [Double](repeating: 0, count: 7)
    var awayTotal: Double = 0
    var firstIns: [Date] = []
    var goalMet = 0
    var goalDays = 0
    var habits: [HabitLine] = []

    var focus: Int { focusByDay.reduce(0, +) }
    var habitsDone: Int { habitsDoneByDay.reduce(0, +) }
    var habitsDue: Int { habitsDueByDay.reduce(0, +) }
    var habitRate: Double? { habitsDue == 0 ? nil : Double(habitsDone) / Double(habitsDue) }
    var tasks: Int { tasksByDay.reduce(0, +) }
    var desk: Double { deskByDay.reduce(0, +) }
    var hasDesk: Bool { deskIsOn && desk + awayTotal >= 60 }
    var perfectDays: Int {
        (0..<counted).filter { habitsDueByDay[$0] > 0 && habitsDoneByDay[$0] == habitsDueByDay[$0] }.count
    }

    /// The average time of the first tap in, over days that had one (needs at least two).
    var usualFirstIn: Date? {
        guard firstIns.count >= 2 else { return nil }
        let seconds = firstIns.map { $0.timeIntervalSince(Day.start($0)) }
        let average = seconds.reduce(0, +) / Double(seconds.count)
        return Day.start().addingTimeInterval(average)
    }
}

// MARK: - Review screen

/// "Your week" at the top of the Review screen.
struct WeeklyReviewCard: View {
    @ObservedObject private var review = WeeklyReview.shared
    @ObservedObject private var store = AppStore.shared
    /// Ticks every 20 s, so a running focus block shows up in today's numbers.
    @ObservedObject private var goal = FocusGoal.shared
    @ObservedObject private var desk = DeskTime.shared
    @State private var weeksBack = WeeklyReview.opensOnLastWeek ? 1 : 0
    @State private var copied = false

    private var shownDate: Date { Day.adding(-7 * weeksBack, to: Date()) }

    var body: some View {
        Panel("Your week") {
            HStack(spacing: 10) {
                if review.isOn { weekPicker }
                Toggle("Weekly review", isOn: $review.isOn)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .help("The week at a glance here, and a note when it's ready on Sunday evening")
            }
        } content: {
            if review.isOn {
                let week = review.summary(weekOf: shownDate)
                let before = review.previous(week)
                content(week, before)
            } else {
                Text("Off. Switch it on for your week at a glance here (focus, habits, tasks and time at your desk), and a note on Sunday evening.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Pieces

    private var weekPicker: some View {
        HStack(spacing: 4) {
            Button {
                weeksBack = min(52, weeksBack + 1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.borderless)
            .help("The week before")
            Text(WeeklyReview.rangeText(WeeklyReview.weekStart(shownDate)))
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .frame(minWidth: 96)
            Button {
                weeksBack = max(0, weeksBack - 1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.borderless)
            .disabled(weeksBack == 0)
            .help("The week after")
            if weeksBack > 0 {
                Button("This week") { weeksBack = 0 }
                    .controlSize(.small)
            }
        }
    }

    private func headline(_ week: WeekSummary) -> String {
        if week.isCurrent {
            if review.isWrappedUp { return "Your week is wrapped up" }
            let today = Date().formatted(.dateTime.weekday(.wide))
            return week.counted <= 1 ? "This week so far: just today" : "This week so far, Monday to \(today)"
        }
        if weeksBack == 1 { return "Last week" }
        return "Week of \(WeeklyReview.rangeText(week.start))"
    }

    @ViewBuilder
    private func content(_ week: WeekSummary, _ before: WeekSummary) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: review.isWrappedUp && week.isCurrent ? "calendar.badge.checkmark" : "calendar")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent))
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline(week))
                        .font(.body.weight(.semibold))
                    Text(review.sentence(week))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: Theme.gap, alignment: .top)],
                      alignment: .leading, spacing: Theme.gap) {
                WeekStatTile(label: "Focus time", value: FocusGoal.text(week.focus),
                             detail: "\(week.sessions) \(week.sessions == 1 ? "session" : "sessions")",
                             change: WeeklyReview.change(Double(week.focus), Double(before.focus),
                                                         describe: { FocusGoal.text(Int($0)) }, steady: 15))
                // The week's most replayed focus song, next to focus time (Views/WeeklyOnRepeat.swift).
                WeeklyOnRepeatTile(week: week)
                WeekStatTile(label: "Habits kept",
                             value: week.habitRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "–",
                             detail: week.habitsDue == 0 ? "None due" : "\(week.habitsDone) of \(week.habitsDue)",
                             change: habitChange(week, before))
                WeekStatTile(label: "Tasks finished", value: "\(week.tasks)",
                             detail: week.counted > 0 ? String(format: "%.1f a day", Double(week.tasks) / Double(week.counted)) : "",
                             change: WeeklyReview.change(Double(week.tasks), Double(before.tasks),
                                                         describe: { "\(Int($0))" }, steady: 1))
                if week.hasDesk {
                    WeekStatTile(label: "At your desk", value: DeskTime.text(week.desk),
                                 detail: "Away \(DeskTime.text(week.awayTotal))",
                                 change: before.hasDesk ? WeeklyReview.change(week.desk, before.desk,
                                                                             describe: { DeskTime.text($0) }, steady: 1800) : nil,
                                 neutral: true)
                }
                // The week's guided breathing breaks (Views/Review/WeeklyBreathe.swift).
                WeeklyBreatheTile(week: week, before: before)
            }

            WeekDayGrid(week: week)

            // Grouped to stay under SwiftUI's ten-views limit.
            Group {
                // The daily focus goal for the week and the streak (Views/WeeklyFocusGoal.swift).
                WeeklyFocusGoalRow(week: week, before: before)

                // Where the week's focus went, by life area (Views/WeeklyFocusAreas.swift).
                WeeklyFocusAreasRow(week: week, before: before)

                // Which of the Focus screen's area goals the week reached (Views/WeeklyAreaGoals.swift).
                WeeklyAreaGoalsRow(week: week, before: before)
            }

            let highlights = review.highlights(week)
            if !highlights.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("HIGHLIGHTS")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .leading)],
                              alignment: .leading, spacing: 8) {
                        ForEach(highlights) { item in
                            Label {
                                Text(item.text)
                                    .lineLimit(1)
                            } icon: {
                                Image(systemName: item.symbol)
                                    .foregroundStyle(item.color)
                            }
                            .font(.callout)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
            }

            // Save to Journal: keeps the week in the Journal (Views/WeeklyJournal.swift).
            WeeklyJournalRow(week: week)

            // Ask Joey about this week: Joey answers from these numbers (Views/WeeklyAsk.swift).
            WeeklyAskRow(week: week)

            settings(week)
        }
    }

    private func habitChange(_ week: WeekSummary, _ before: WeekSummary) -> (text: String, up: Bool?)? {
        guard let now = week.habitRate, let then = before.habitRate else { return nil }
        let points = Int(((now - then) * 100).rounded())
        if abs(points) < 3 { return ("About the same as last week", nil) }
        return ("\(abs(points)) points \(points > 0 ? "up" : "down") on last week", points > 0)
    }

    private func settings(_ week: WeekSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Toggle("Tell me when it's ready on", isOn: $review.notify)
                Picker("Day", selection: $review.weekday) {
                    ForEach(WeeklyReview.mondayFirst, id: \.self) { number in
                        Text(Calendar.current.weekdaySymbols[number - 1]).tag(number)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!review.notify)
                DatePicker("at", selection: Binding(get: { review.reviewTimeOfDay }, set: { review.reviewTimeOfDay = $0 }),
                           displayedComponents: .hourAndMinute)
                    .fixedSize()
                    .disabled(!review.notify)
                Toggle("Sound", isOn: $review.sound)
                    .disabled(!review.notify)
                Spacer(minLength: 8)
                Button {
                    review.tryIt()
                } label: {
                    Label("Try it", systemImage: "bell")
                }
                .help("Show the notification now, with this week so far")
                Button {
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.setString(review.text(week), forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy as text", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .help("Copy this week's numbers and highlights, to paste into a note or the Journal")
            }
            Group {
                WeeklyFocusGoalSwitch()
                WeeklyFocusAreasSwitch()
                WeeklyAreaGoalsSwitch()
                WeeklyOnRepeatSwitch()
                WeeklyBreatheSwitch()
            }
            Text(footer)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: String {
        let next = review.nextDescription()
        if let last = review.last { return "\(next). \(last)" }
        return "\(next). Weeks run Monday to Sunday; changes are compared with the same days of the week before. Settings stay on this Mac."
    }
}

/// A tile like StatTile with a coloured "compared with last week" line.
private struct WeekStatTile: View {
    var label: String
    var value: String
    var detail: String
    var change: (text: String, up: Bool?)?
    /// More isn't better or worse (time at the desk): no green or red.
    var neutral = false

    var body: some View {
        Surface(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(value)
                        .font(.stat(26))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    if let up = change?.up {
                        Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
                    }
                    Text(change?.text ?? " ")
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(color)
            }
        }
    }

    private var color: Color {
        guard !neutral, let up = change?.up else { return .secondary }
        return up ? Theme.good : Theme.warn
    }
}

/// Monday to Sunday side by side: a little bar per day for focus, habits, tasks and desk time.
private struct WeekDayGrid: View {
    var week: WeekSummary

    private struct Row: Identifiable {
        var title: String
        var color: Color
        var fraction: (Int) -> Double
        var text: (Int) -> String
        var help: (Int) -> String
        var id: String { title }
    }

    private var rows: [Row] {
        let focusTop = Double(max(1, week.focusByDay.max() ?? 1))
        let tasksTop = Double(max(1, week.tasksByDay.max() ?? 1))
        let deskTop = max(3600, week.deskByDay.max() ?? 3600)
        var result = [
            Row(title: "Focus", color: Theme.accent,
                fraction: { Double(week.focusByDay[$0]) / focusTop },
                text: { week.focusByDay[$0] == 0 ? "–" : FocusGoal.text(week.focusByDay[$0]) },
                help: { "\(FocusGoal.text(week.focusByDay[$0])) of focus" }),
            Row(title: "Habits", color: Theme.good,
                fraction: { week.habitsDueByDay[$0] == 0 ? 0 : Double(week.habitsDoneByDay[$0]) / Double(week.habitsDueByDay[$0]) },
                text: { week.habitsDueByDay[$0] == 0 ? "–" : "\(week.habitsDoneByDay[$0])/\(week.habitsDueByDay[$0])" },
                help: { week.habitsDueByDay[$0] == 0 ? "No habits due" : "\(week.habitsDoneByDay[$0]) of \(week.habitsDueByDay[$0]) habits done" }),
            Row(title: "Tasks", color: Theme.seriesA,
                fraction: { Double(week.tasksByDay[$0]) / tasksTop },
                text: { week.tasksByDay[$0] == 0 ? "–" : "\(week.tasksByDay[$0])" },
                help: { "\(week.tasksByDay[$0]) \(week.tasksByDay[$0] == 1 ? "task" : "tasks") finished" }),
        ]
        if week.hasDesk {
            result.append(Row(title: "At desk", color: Theme.seriesB,
                              fraction: { week.deskByDay[$0] / deskTop },
                              text: { week.deskByDay[$0] < 60 ? "–" : String(format: "%.1f h", week.deskByDay[$0] / 3600) },
                              help: { "\(DeskTime.text(week.deskByDay[$0])) at your desk" }))
        }
        return result
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 10) {
            GridRow {
                Text("")
                ForEach(0..<7, id: \.self) { i in
                    Text(week.days[i].formatted(.dateTime.weekday(.abbreviated)))
                        .font(.caption.weight(isToday(i) ? .bold : .semibold))
                        .foregroundStyle(isToday(i) ? Theme.accent : .secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(rows) { row in
                GridRow {
                    Text(row.title)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(minWidth: 60, alignment: .leading)
                    ForEach(0..<7, id: \.self) { i in
                        cell(row, i)
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    private func isToday(_ i: Int) -> Bool { Day.isSameDay(week.days[i], Date()) }

    @ViewBuilder
    private func cell(_ row: Row, _ i: Int) -> some View {
        let future = i >= week.counted
        let fraction = future ? 0 : min(1, max(0, row.fraction(i)))
        VStack(spacing: 3) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Theme.track.opacity(future ? 0.4 : 1))
                RoundedRectangle(cornerRadius: 4)
                    .fill(row.color)
                    .frame(height: 28 * fraction)
            }
            .frame(height: 28)
            .frame(maxWidth: 46)
            Text(future ? " " : row.text(i))
                .font(.caption)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .help(future ? "Still to come" : "\(week.days[i].formatted(.dateTime.weekday(.wide).day().month(.abbreviated))): \(row.help(i))")
    }
}

import SwiftUI
import AppKit
import UserNotifications

/// The notification category for the yearly review, so the app's notification delegate
/// (HabitNudgeNotifications in HabitNudge.swift) can tell it apart and open Review on a click.
let yearlyReviewCategory = "yearly.review"

/// Yearly review in December: the year month by month on the Review screen.
/// A "Your year" card (under "Your month") shows one calendar year: focus, habits, tasks, mood and
/// (if Tap In's desk time is on) time at your desk, compared with the same days of the year before;
/// the twelve months side by side (per day, so a month still going compares fairly); and highlights
/// (best month, best focus day, longest focus run, strongest habit). The card opens up in December and
/// stays through January (on the 1st of January it opens on last year); "Show all year round" keeps it
/// open the rest of the year. "Save to Journal" adds the year's summary to the Journal note for 31 Dec
/// (or today while the year is still going); saving again replaces the same block and "Take it out"
/// removes exactly what was added. On 31 Dec (6:00 pm unless changed) a Mac notification says the year
/// is ready, and it can save to the Journal by itself then (off by default).
/// It reads MonthlyReview's month numbers (AppStore and DeskTime); the Journal lives in AppStore.shared,
/// so the note syncs like anything else written there. Nothing new goes online; Tap In is only read.
/// Mac-only settings in UserDefaults (yearlyReview.*).
@MainActor
final class YearlyReview: ObservableObject {
    static let shared = YearlyReview()

    private enum K {
        static let on = "yearlyReview.on"
        static let allYear = "yearlyReview.allYear"
        static let notify = "yearlyReview.notify"
        static let minutes = "yearlyReview.minutes"
        static let sound = "yearlyReview.sound"
        static let sentYear = "yearlyReview.sentYear"
        static let last = "yearlyReview.last"
        static let auto = "yearlyReview.auto"
        static let mood = "yearlyReview.mood"
        static let saved = "yearlyReview.saved"
        static let autoYear = "yearlyReview.autoYear"
        static let journalLast = "yearlyReview.journalLast"
    }

    /// Show the "Your year" card on the Review screen.
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on) } }
    /// Keep the card open outside December and January too.
    @Published var allYear: Bool { didSet { defaults.set(allYear, forKey: K.allYear) } }
    /// A Mac notification on 31 Dec when the year is ready.
    @Published var notify: Bool { didSet { defaults.set(notify, forKey: K.notify); if notify { askPermission() } } }
    /// When it comes on 31 Dec, in minutes after midnight (6:00 pm = 1080).
    @Published var minutes: Int { didSet { defaults.set(minutes, forKey: K.minutes) } }
    @Published var sound: Bool { didSet { defaults.set(sound, forKey: K.sound) } }
    /// Save the year to the Journal by itself on 31 Dec.
    @Published var autoSave: Bool { didSet { defaults.set(autoSave, forKey: K.auto) } }
    /// Keep the "Mood" line in the Journal copy.
    @Published var includeMood: Bool { didSet { defaults.set(includeMood, forKey: K.mood) } }
    /// Year key (its 1 Jan) → what was put in the Journal.
    @Published private(set) var saved: [String: WeeklyJournal.Entry] = [:]
    /// What the notification did last, for the card's footer.
    @Published private(set) var last: String?
    /// What happened last time it saved to the Journal by itself.
    @Published private(set) var journalLast: String?

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    /// A year is 365 days of numbers: worked out at most every 20 seconds for this year (past years every 10 minutes).
    private var cache: [String: (at: Date, summary: YearSummary)] = [:]

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [K.on: true, K.allYear: false, K.notify: true, K.minutes: 18 * 60,
                              K.sound: true, K.auto: false, K.mood: true])
        isOn = d.bool(forKey: K.on)
        allYear = d.bool(forKey: K.allYear)
        notify = d.bool(forKey: K.notify)
        minutes = max(0, min(24 * 60 - 1, d.integer(forKey: K.minutes)))
        sound = d.bool(forKey: K.sound)
        autoSave = d.bool(forKey: K.auto)
        includeMood = d.bool(forKey: K.mood)
        last = d.string(forKey: K.last)
        journalLast = d.string(forKey: K.journalLast)
        if let data = d.data(forKey: K.saved),
           let decoded = try? JSONDecoder().decode([String: WeeklyJournal.Entry].self, from: data) {
            saved = decoded
        }

        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in YearlyReview.shared.check() }
        }
        // Catches up straight after the Mac wakes, if the time passed while it slept (same day only).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(30))
                YearlyReview.shared.check()
            }
        }
    }

    private func askPermission() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    // MARK: Years

    /// 1 January of the year that holds `date`.
    nonisolated static func yearStart(_ date: Date = Date()) -> Date {
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year], from: date)) ?? Day.start(date)
    }

    /// 1 January of this year, or of a year before it.
    nonisolated static func yearStart(yearsBack: Int) -> Date {
        Calendar.current.date(byAdding: .year, value: -yearsBack, to: yearStart()) ?? yearStart()
    }

    /// "2026".
    nonisolated static func name(_ start: Date) -> String {
        String(Calendar.current.component(.year, from: start))
    }

    /// December and January: the card is open without "Show all year round".
    nonisolated static var inSeason: Bool {
        let month = Calendar.current.component(.month, from: Date())
        return month == 12 || month == 1
    }

    /// In January the new year has barely started, so the card opens on last year.
    nonisolated static var opensOnLastYear: Bool {
        Calendar.current.component(.month, from: Date()) == 1
    }

    var defaultYearsBack: Int { Self.opensOnLastYear ? 1 : 0 }

    /// The card is showing the whole year (rather than the "opens up in December" line).
    var showsYear: Bool { allYear || Self.inSeason }

    // MARK: Numbers

    func summary(yearsBack: Int) -> YearSummary {
        summary(start: Self.yearStart(yearsBack: yearsBack))
    }

    /// The year starting on `start`. With `sameDaysAs`, only the same days as that (unfinished) year
    /// are counted in each month, to compare like with like.
    func summary(start: Date, sameDaysAs other: YearSummary? = nil) -> YearSummary {
        let limits: [Int]? = (other?.isCurrent ?? false) ? other?.months.map { max(1, $0.counted) } : nil
        let key = Day.key(start) + "|" + (limits.map { $0.map(String.init).joined(separator: ",") } ?? "all")
        let now = Date()
        let cal = Calendar.current
        let isCurrent = cal.isDate(start, equalTo: now, toGranularity: .year)
        if let hit = cache[key], now.timeIntervalSince(hit.at) < (isCurrent ? 20 : 600) {
            return hit.summary
        }
        let today = Day.start()
        var months: [MonthSummary] = []
        for i in 0..<(limits?.count ?? 12) {
            guard let monthStart = cal.date(byAdding: .month, value: i, to: start), monthStart <= today else { break }
            months.append(MonthlyReview.shared.summary(start: monthStart, dayLimit: limits?[i]))
        }
        let days = cal.range(of: .day, in: .year, for: start)?.count ?? 365
        let result = YearSummary(start: start, months: months, isCurrent: isCurrent, daysInYear: days)
        if cache.count > 24 { cache.removeAll() }
        cache[key] = (now, result)
        return result
    }

    /// The same days of the year before, to compare with.
    func previous(_ year: YearSummary) -> YearSummary {
        let start = Calendar.current.date(byAdding: .year, value: -1, to: year.start) ?? year.start
        return summary(start: start, sameDaysAs: year)
    }

    static func yearsBack(of year: YearSummary) -> Int {
        max(0, Calendar.current.dateComponents([.year], from: year.start, to: yearStart()).year ?? 0)
    }

    // MARK: Words

    /// "12 h more than last year", for the tiles.
    static func change(_ now: Double, _ before: Double, describe: (Double) -> String, steady: Double) -> (text: String, up: Bool?)? {
        let difference = now - before
        if abs(difference) < steady { return ("About the same as last year", nil) }
        return ("\(describe(abs(difference))) \(difference > 0 ? "more" : "less") than last year", difference > 0)
    }

    /// A few short, true things about the year, with a symbol and colour each.
    func highlights(_ y: YearSummary) -> [WeekSummary.Highlight] {
        var result: [WeekSummary.Highlight] = []
        let active = y.months.filter { $0.hasAnything }
        let monthName: (MonthSummary) -> String = { $0.start.formatted(.dateTime.month(.wide)) }

        if active.count >= 2, let best = active.max(by: { $0.focusPerDay < $1.focusPerDay }), best.focus > 0 {
            result.append(.init(symbol: "timer", color: Theme.accent,
                                text: "Best month for focus: \(monthName(best)), \(FocusGoal.text(Int(best.focusPerDay.rounded()))) a day"))
        }
        if let day = y.bestFocusDay {
            result.append(.init(symbol: "bolt.fill", color: Theme.accent,
                                text: "Best focus day: \(day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))), \(FocusGoal.text(day.minutes))"))
        }
        if let run = y.longestFocusRun, run.days >= 3 {
            result.append(.init(symbol: "flame.fill", color: Theme.ember,
                                text: "Longest focus run: \(run.days) days in a row, to \(run.end.formatted(.dateTime.day().month(.abbreviated)))"))
        }
        let habitMonths = active.filter { $0.habitRate != nil }
        if habitMonths.count >= 2, let best = habitMonths.max(by: { ($0.habitRate ?? 0) < ($1.habitRate ?? 0) }),
           let rate = best.habitRate, rate > 0 {
            result.append(.init(symbol: "checkmark.circle.fill", color: Theme.good,
                                text: "Best month for habits: \(monthName(best)), \(Int((rate * 100).rounded()))% kept"))
        }
        if y.perfectDays > 0 {
            result.append(.init(symbol: "checkmark.seal.fill", color: Theme.good,
                                text: "Every habit done on \(y.perfectDays) \(y.perfectDays == 1 ? "day" : "days")"))
        }
        let habits = y.habits
        if let top = habits.first, top.done > 0 {
            result.append(.init(symbol: top.habit.symbol, color: top.habit.area.color,
                                text: "Strongest habit: \(top.habit.name), \(top.done) of \(top.due)"))
        }
        if let slipped = habits.filter({ $0.due >= 10 && $0.rate < 0.6 }).min(by: { $0.rate < $1.rate }),
           slipped.habit.id != habits.first?.habit.id {
            result.append(.init(symbol: "arrow.uturn.down", color: Theme.warn,
                                text: "Slipped: \(slipped.habit.name), \(slipped.done) of \(slipped.due)"))
        }
        if active.count >= 2, let busiest = active.max(by: { $0.tasks < $1.tasks }), busiest.tasks > 0 {
            result.append(.init(symbol: "checklist", color: Theme.seriesA,
                                text: "Most tasks: \(monthName(busiest)), \(busiest.tasks) finished"))
        }
        if y.goalIsOn, y.goalDays > 0 {
            result.append(.init(symbol: "target", color: y.goalMet == y.goalDays ? Theme.good : Theme.accent,
                                text: "Focus goal reached on \(y.goalMet) of \(y.goalDays) goal days"))
        }
        let moodMonths = active.filter { $0.moodAverage != nil }
        if moodMonths.count >= 2, let happiest = moodMonths.max(by: { ($0.moodAverage ?? 0) < ($1.moodAverage ?? 0) }) {
            result.append(.init(symbol: "face.smiling", color: Theme.ember,
                                text: "Happiest month: \(monthName(happiest)), mostly \(Mood.name(Int((happiest.moodAverage ?? 3).rounded())))"))
        } else if let mood = y.moodAverage {
            result.append(.init(symbol: "face.smiling", color: Theme.ember,
                                text: "Mood: mostly \(Mood.name(Int(mood.rounded()))) (\(y.moods.count) \(y.moods.count == 1 ? "day" : "days") logged)"))
        }
        return result
    }

    /// One sentence for the top of the card.
    func sentence(_ y: YearSummary) -> String {
        var parts = ["\(FocusGoal.text(y.focus)) of focus"]
        if let rate = y.habitRate { parts.append("\(Int((rate * 100).rounded()))% of habits kept") }
        parts.append("\(y.tasks) \(y.tasks == 1 ? "task" : "tasks") finished")
        if y.hasDesk { parts.append("\(DeskTime.text(y.desk)) at your desk") }
        let joined = ListFormatter.localizedString(byJoining: parts)
        return joined.prefix(1).uppercased() + joined.dropFirst() + "."
    }

    /// The whole year as plain text (Copy as text, and the Journal).
    func text(_ y: YearSummary) -> String {
        let soFar = y.isCurrent && y.counted < y.daysInYear ? " (so far, \(y.counted) of \(y.daysInYear) days)" : ""
        var lines = [Self.name(y.start) + soFar]
        lines.append("Focus: \(FocusGoal.text(y.focus)) in \(y.sessions) \(y.sessions == 1 ? "session" : "sessions") (\(FocusGoal.text(Int(y.focusPerDay.rounded()))) a day)")
        if let rate = y.habitRate {
            lines.append("Habits: \(Int((rate * 100).rounded()))% kept (\(y.habitsDone) of \(y.habitsDue))")
        }
        lines.append("Tasks: \(y.tasks) finished (\(String(format: "%.1f", y.tasksPerDay)) a day)")
        if let sleep = y.sleepAverage { lines.append("Sleep: \(String(format: "%.1f", sleep)) h a night on average") }
        if y.hasDesk { lines.append("At your desk: \(DeskTime.text(y.desk)), away \(DeskTime.text(y.awayTotal))") }
        let active = y.months.filter { $0.hasAnything }
        if !active.isEmpty {
            lines.append("Month by month:")
            for m in active {
                var parts = ["focus \(FocusGoal.text(Int(m.focusPerDay.rounded()))) a day"]
                if let rate = m.habitRate { parts.append("habits \(Int((rate * 100).rounded()))%") }
                parts.append("\(m.tasks) \(m.tasks == 1 ? "task" : "tasks")")
                if let mood = m.moodAverage { parts.append("mood \(String(format: "%.1f", mood))") }
                lines.append("  \(MonthlyReview.shortName(m.start)): " + parts.joined(separator: ", "))
            }
        }
        // Where the focus went, by life area (Views/YearlyFocusAreas.swift).
        if let areaLine = YearlyFocusAreas.textLine(y) { lines.append(areaLine) }
        // The weekly area goals across the year (Views/YearlyAreaGoals.swift).
        if let goalsLine = YearlyAreaGoals.textLine(y) { lines.append(goalsLine) }
        // The year's most replayed focus song, and each month's (Views/YearlyOnRepeat.swift).
        lines.append(contentsOf: YearlyOnRepeat.textLines(y))
        for h in highlights(y) { lines.append("• " + h.text) }
        return lines.joined(separator: "\n")
    }

    // MARK: When (31 December)

    /// The notification time on 31 Dec of the year that holds `date`.
    func reviewTime(inYearOf date: Date = Date()) -> Date? {
        let cal = Calendar.current
        var parts = DateComponents()
        parts.year = cal.component(.year, from: date)
        parts.month = 12
        parts.day = 31
        parts.hour = minutes / 60
        parts.minute = minutes % 60
        return cal.date(from: parts)
    }

    var reviewTimeOfDay: Date {
        get { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            minutes = (parts.hour ?? 18) * 60 + (parts.minute ?? 0)
        }
    }

    /// 31 Dec, at or after the notification time.
    private func isDue(_ now: Date) -> Bool {
        guard let time = reviewTime(inYearOf: now) else { return false }
        return now >= time && Day.isSameDay(now, time)
    }

    /// Runs every minute: on 31 Dec, once its time has come, saves the year to the Journal (if that's
    /// switched on) and sends the notification. Only on 31 Dec itself.
    func check(now: Date = Date()) {
        guard isOn, isDue(now) else { return }
        let key = Self.name(Self.yearStart(now))
        if autoSave, defaults.string(forKey: K.autoYear) != key {
            defaults.set(key, forKey: K.autoYear)
            let year = summary(yearsBack: 0)
            if year.hasAnything {
                let day = save(year)
                let text = "Saved \(Self.name(year.start)) to \(WeeklyJournal.shared.dayPhrase(day)) by itself on 31 Dec at \(now.formatted(date: .omitted, time: .shortened))."
                journalLast = text
                defaults.set(text, forKey: K.journalLast)
            }
        }
        if notify, defaults.string(forKey: K.sentYear) != key {
            defaults.set(key, forKey: K.sentYear)
            post(summary(yearsBack: 0), trial: false)
        }
    }

    // MARK: The notification

    /// Shows the notification now, with the year the card opens on.
    func tryIt() {
        post(summary(yearsBack: defaultYearsBack), trial: true)
    }

    private func post(_ y: YearSummary, trial: Bool) {
        let content = UNMutableNotificationContent()
        content.title = "Your year: \(Self.name(y.start))\(y.isCurrent && y.counted < y.daysInYear - 1 ? " so far" : "")"
        var body = "Focus \(FocusGoal.text(y.focus))"
        if let rate = y.habitRate { body += ". Habits \(Int((rate * 100).rounded()))%" }
        body += ". \(y.tasks) \(y.tasks == 1 ? "task" : "tasks") done"
        if let mood = y.moodAverage { body += ". Mood mostly \(Mood.name(Int(mood.rounded())))" }
        body += ". Click to see the year month by month."
        content.body = body
        content.categoryIdentifier = yearlyReviewCategory
        if sound { content.sound = .default }
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
                await MainActor.run { YearlyReview.shared.note("Couldn't show the notification: notifications for Life Dashboard are turned off in System Settings, Notifications.") }
                return
            }
            try? await center.add(UNNotificationRequest(identifier: "yearly.review", content: content, trigger: nil))
        }
        let when = Date().formatted(date: .omitted, time: .shortened)
        note(trial ? "Showed a test notification at \(when)."
                   : "Told you about \(Self.name(y.start)) at \(when) on 31 Dec.")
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
        guard notify else { return "No notification: the card is here whenever you look" }
        let time = reviewTimeOfDay.formatted(date: .omitted, time: .shortened)
        if isDue(now), defaults.string(forKey: K.sentYear) != Self.name(Self.yearStart(now)) { return "Any moment now" }
        if let due = reviewTime(inYearOf: now), now < due {
            return Day.isSameDay(now, due) ? "Next: today at \(time)" : "Next: 31 Dec at \(time)"
        }
        return "Next: 31 Dec next year at \(time)"
    }

    // MARK: Journal

    private func keep(_ entries: [String: WeeklyJournal.Entry]) {
        var kept = entries
        if kept.count > 20 {
            for key in kept.keys.sorted().prefix(kept.count - 20) { kept.removeValue(forKey: key) }
        }
        saved = kept
        if let data = try? JSONEncoder().encode(kept) { defaults.set(data, forKey: K.saved) }
    }

    /// The Journal day a year goes into: 31 Dec, or today while the year is still going.
    func day(for year: YearSummary) -> Date {
        let lastDay = Day.adding(year.daysInYear - 1, to: year.start)
        let today = Day.start()
        return lastDay > today ? today : lastDay
    }

    /// The block that goes into the Journal: the same text as "Copy as text", headed "Yearly review".
    func block(_ year: YearSummary) -> String {
        var lines = text(year).components(separatedBy: "\n")
        lines[0] = "Yearly review: " + lines[0]
        if !includeMood {
            lines.removeAll { $0.hasPrefix("• Mood: ") || $0.hasPrefix("• Happiest month: ") }
            lines = lines.map { $0.replacingOccurrences(of: #", mood \d\.\d$"#, with: "", options: .regularExpression) }
        }
        return lines.joined(separator: "\n")
    }

    func status(_ year: YearSummary) -> WeeklyJournal.Status {
        guard let entry = saved[Day.key(year.start)] else { return .notSaved }
        let note = Day.date(fromKey: entry.day).map { AppStore.shared.log($0).note } ?? ""
        guard note.contains(entry.text) else { return .edited(entry) }
        return entry.text == block(year) ? .saved(entry) : .outdated(entry)
    }

    /// Adds the year to the Journal, or replaces the copy saved before if it's still there untouched.
    @discardableResult
    func save(_ year: YearSummary) -> Date {
        let yearKey = Day.key(year.start)
        let text = block(year)
        let store = AppStore.shared
        var target = day(for: year)

        if let old = saved[yearKey], let oldDay = Day.date(fromKey: old.day),
           store.log(oldDay).note.contains(old.text) {
            target = oldDay
            store.updateLog(oldDay) { log in
                if let range = log.note.range(of: old.text, options: .backwards) {
                    log.note.replaceSubrange(range, with: text)
                }
            }
        } else {
            store.updateLog(target) { log in
                log.note = log.note.isEmpty ? text : log.note + "\n\n" + text
            }
        }
        var entries = saved
        entries[yearKey] = WeeklyJournal.Entry(day: Day.key(target), text: text, at: Date())
        keep(entries)
        return target
    }

    /// Takes the saved block back out of the Journal (only the exact text that was added).
    func remove(_ year: YearSummary) {
        let yearKey = Day.key(year.start)
        guard let entry = saved[yearKey] else { return }
        if let day = Day.date(fromKey: entry.day) {
            AppStore.shared.updateLog(day) { log in
                for piece in ["\n\n" + entry.text, entry.text + "\n\n", entry.text] {
                    if let range = log.note.range(of: piece, options: .backwards) {
                        log.note.removeSubrange(range)
                        break
                    }
                }
            }
        }
        var entries = saved
        entries.removeValue(forKey: yearKey)
        keep(entries)
    }
}

// MARK: - One year's numbers

struct YearSummary {
    var start: Date
    /// The months that have started, January first (all twelve for a past year).
    var months: [MonthSummary]
    var isCurrent: Bool
    var daysInYear: Int

    var counted: Int { months.reduce(0) { $0 + $1.counted } }
    var goalIsOn: Bool { months.contains { $0.goalIsOn } }
    var deskIsOn: Bool { months.contains { $0.deskIsOn } }
    var focus: Int { months.reduce(0) { $0 + $1.focus } }
    var sessions: Int { months.reduce(0) { $0 + $1.sessions } }
    var habitsDone: Int { months.reduce(0) { $0 + $1.habitsDone } }
    var habitsDue: Int { months.reduce(0) { $0 + $1.habitsDue } }
    var habitRate: Double? { habitsDue == 0 ? nil : Double(habitsDone) / Double(habitsDue) }
    var tasks: Int { months.reduce(0) { $0 + $1.tasks } }
    var desk: Double { months.reduce(0) { $0 + $1.desk } }
    var awayTotal: Double { months.reduce(0) { $0 + $1.awayTotal } }
    var hasDesk: Bool { deskIsOn && desk + awayTotal >= 60 }
    var goalMet: Int { months.reduce(0) { $0 + $1.goalMet } }
    var goalDays: Int { months.reduce(0) { $0 + $1.goalDays } }
    var perfectDays: Int { months.reduce(0) { $0 + $1.perfectDays } }
    var moods: [Int] { months.flatMap(\.moods) }
    var sleeps: [Double] { months.flatMap(\.sleeps) }

    private var countedDays: Double { Double(max(1, counted)) }
    var focusPerDay: Double { Double(focus) / countedDays }
    var tasksPerDay: Double { Double(tasks) / countedDays }
    var moodAverage: Double? { moods.isEmpty ? nil : Double(moods.reduce(0, +)) / Double(moods.count) }
    var sleepAverage: Double? { sleeps.isEmpty ? nil : sleeps.reduce(0, +) / Double(sleeps.count) }
    var hasAnything: Bool { months.contains { $0.hasAnything } }

    /// Each habit over the whole year, strongest first.
    var habits: [WeekSummary.HabitLine] {
        var lines: [UUID: WeekSummary.HabitLine] = [:]
        for month in months {
            for line in month.habits {
                var merged = lines[line.id] ?? WeekSummary.HabitLine(habit: line.habit)
                merged.done += line.done
                merged.due += line.due
                lines[line.id] = merged
            }
        }
        return lines.values.sorted { $0.rate == $1.rate ? $0.done > $1.done : $0.rate > $1.rate }
    }

    /// The day with the most focus.
    var bestFocusDay: (date: Date, minutes: Int)? {
        var best: (date: Date, minutes: Int)?
        for month in months {
            for i in 0..<month.counted where month.focusByDay[i] > (best?.minutes ?? 0) {
                best = (month.days[i], month.focusByDay[i])
            }
        }
        return best
    }

    /// The most days in a row with some focus, and the day it ended.
    var longestFocusRun: (days: Int, end: Date)? {
        var best: (days: Int, end: Date)?
        var run = 0
        for month in months {
            for i in 0..<month.counted {
                if month.focusByDay[i] > 0 {
                    run += 1
                    if run > (best?.days ?? 0) { best = (run, month.days[i]) }
                } else {
                    run = 0
                }
            }
        }
        return best
    }
}

// MARK: - Review screen

/// "Your year" on the Review screen, under "Your month".
struct YearlyReviewCard: View {
    @ObservedObject private var review = YearlyReview.shared
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var desk = DeskTime.shared
    @State private var yearsBack = YearlyReview.opensOnLastYear ? 1 : 0
    @State private var copied = false

    var body: some View {
        Panel("Your year") {
            HStack(spacing: 10) {
                if review.isOn && review.showsYear { yearPicker }
                Toggle("Yearly review", isOn: $review.isOn)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .help("The year month by month here, with a Save to Journal on 31 Dec")
            }
        } content: {
            if !review.isOn {
                Text("Off. Switch it on for your year month by month here (focus, habits, tasks and mood), with a Save to Journal on 31 Dec.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !review.showsYear {
                waiting
            } else {
                let year = review.summary(yearsBack: yearsBack)
                if year.hasAnything {
                    content(year, review.previous(year))
                } else {
                    Text("Nothing was recorded in \(YearlyReview.name(year.start)).")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Pieces

    /// Outside December and January: one line, and a way to look now.
    private var waiting: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your year opens up here in December")
                    .font(.callout.weight(.medium))
                Text("The year month by month, with a Save to Journal and a note on 31 Dec. It stays through January.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button {
                review.allYear = true
            } label: {
                Label("Show the year so far", systemImage: "eye")
            }
            .help("Keeps this card open all year round (switch it back at the bottom of the card)")
        }
    }

    private var yearPicker: some View {
        HStack(spacing: 4) {
            Button {
                yearsBack = min(5, yearsBack + 1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.borderless)
            .help("The year before")
            Text(YearlyReview.name(YearlyReview.yearStart(yearsBack: yearsBack)))
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .frame(minWidth: 50)
            Button {
                yearsBack = max(0, yearsBack - 1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.borderless)
            .disabled(yearsBack == 0)
            .help("The year after")
            if yearsBack > 0 {
                Button("This year") { yearsBack = 0 }
                    .controlSize(.small)
            }
        }
    }

    private func headline(_ year: YearSummary) -> String {
        let name = YearlyReview.name(year.start)
        if year.isCurrent {
            if year.counted >= year.daysInYear { return "Last day of \(name)" }
            return "\(name) so far, \(year.counted) of \(year.daysInYear) days"
        }
        if yearsBack == 1 { return "Last year, \(name)" }
        return name
    }

    @ViewBuilder
    private func content(_ year: YearSummary, _ before: YearSummary) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent))
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline(year))
                        .font(.body.weight(.semibold))
                    Text(review.sentence(year))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            tiles(year, before)

            YearMonthsGrid(year: year, showDesk: year.hasDesk)

            Group {
                // Where the year's focus went, by life area, month by month (Views/YearlyFocusAreas.swift).
                YearlyFocusAreasRow(year: year, before: before)
                // The weekly area goals across the year, month by month (Views/YearlyAreaGoals.swift).
                YearlyAreaGoalsRow(year: year)
                // The top focus song of each month, hidden unless two months have one (Views/YearlyOnRepeat.swift).
                YearlyOnRepeatMonthsRow(year: year)
            }

            let highlights = review.highlights(year)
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

            // Ask Joey about this year: Joey answers from these numbers (get_year, Views/YearlyAsk.swift).
            YearlyAskRow(year: year)

            YearlyJournalRow(year: year)

            YearlyReviewSettings()

            HStack(spacing: 12) {
                Text("Months side by side are per day, so a month still going compares fairly; changes are compared with the same days of last year. Settings stay on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button {
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.setString(review.text(year), forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy as text", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .help("Copy this year's numbers, months and highlights, to paste into a note or the Journal")
            }
        }
    }

    private func tiles(_ year: YearSummary, _ before: YearSummary) -> some View {
        let compare = before.hasAnything
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: Theme.gap, alignment: .top)],
                         alignment: .leading, spacing: Theme.gap) {
            YearStatTile(label: "Focus time", value: FocusGoal.text(year.focus),
                         detail: "\(FocusGoal.text(Int(year.focusPerDay.rounded()))) a day",
                         change: compare ? YearlyReview.change(Double(year.focus), Double(before.focus),
                                                               describe: { FocusGoal.text(Int($0)) }, steady: 60) : nil)
            // The year's most replayed focus song, hidden when none played twice (Views/YearlyOnRepeat.swift).
            YearlyOnRepeatTile(year: year)
            YearStatTile(label: "Habits kept",
                         value: year.habitRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "–",
                         detail: year.habitsDue == 0 ? "None due" : "\(year.habitsDone) of \(year.habitsDue)",
                         change: compare ? habitChange(year, before) : nil)
            YearStatTile(label: "Tasks finished", value: "\(year.tasks)",
                         detail: String(format: "%.1f a day", year.tasksPerDay),
                         change: compare ? YearlyReview.change(Double(year.tasks), Double(before.tasks),
                                                               describe: { "\(Int($0))" }, steady: 5) : nil)
            if let mood = year.moodAverage {
                YearStatTile(label: "Mood", value: String(format: "%.1f", mood),
                             detail: "\(Mood.name(Int(mood.rounded()))), \(year.moods.count) \(year.moods.count == 1 ? "day" : "days")",
                             change: moodChange(mood, before.moodAverage))
            }
            if year.hasDesk {
                YearStatTile(label: "At your desk", value: DeskTime.text(year.desk),
                             detail: "Away \(DeskTime.text(year.awayTotal))",
                             change: before.hasDesk ? YearlyReview.change(year.desk, before.desk,
                                                                          describe: { DeskTime.text($0) }, steady: 3600 * 5) : nil,
                             neutral: true)
            }
        }
    }

    private func habitChange(_ year: YearSummary, _ before: YearSummary) -> (text: String, up: Bool?)? {
        guard let now = year.habitRate, let then = before.habitRate else { return nil }
        let points = Int(((now - then) * 100).rounded())
        if abs(points) < 3 { return ("About the same as last year", nil) }
        return ("\(abs(points)) points \(points > 0 ? "up" : "down") on last year", points > 0)
    }

    private func moodChange(_ now: Double, _ before: Double?) -> (text: String, up: Bool?)? {
        guard let before else { return nil }
        let difference = now - before
        if abs(difference) < 0.2 { return ("About the same as last year", nil) }
        return ("\(String(format: "%.1f", abs(difference))) \(difference > 0 ? "higher" : "lower") than last year", difference > 0)
    }
}

/// A tile like StatTile with a coloured "compared with last year" line.
private struct YearStatTile: View {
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

/// The twelve months of the year side by side: a little bar per month, per day (focus a day,
/// habits kept, tasks a day, mood and desk time). Months still to come are left empty.
private struct YearMonthsGrid: View {
    var year: YearSummary
    var showDesk: Bool

    private struct Row: Identifiable {
        var title: String
        var color: Color
        var value: (MonthSummary) -> Double?
        var top: Double
        var text: (Double) -> String
        var id: String { title }
    }

    private var starts: [Date] {
        (0..<12).map { Calendar.current.date(byAdding: .month, value: $0, to: year.start) ?? year.start }
    }

    private var rows: [Row] {
        let months = year.months
        let focusTop = max(1, months.map { $0.focusPerDay }.max() ?? 1)
        let tasksTop = max(0.1, months.map { $0.tasksPerDay }.max() ?? 1)
        var result: [Row] = [
            Row(title: "Focus a day", color: Theme.accent,
                value: { $0.hasAnything ? $0.focusPerDay : nil }, top: focusTop,
                text: { FocusGoal.text(Int($0.rounded())) }),
            Row(title: "Habits kept", color: Theme.good,
                value: { $0.habitRate }, top: 1,
                text: { "\(Int(($0 * 100).rounded()))%" }),
            Row(title: "Tasks a day", color: Theme.seriesA,
                value: { $0.hasAnything ? $0.tasksPerDay : nil }, top: tasksTop,
                text: { String(format: "%.1f", $0) }),
        ]
        if months.contains(where: { $0.moodAverage != nil }) {
            result.append(Row(title: "Mood", color: Theme.ember,
                              value: { $0.moodAverage }, top: 5,
                              text: { String(format: "%.1f", $0) }))
        }
        if showDesk {
            let deskTop = max(3600, months.map { $0.hasDesk ? $0.desk / Double(max(1, $0.counted)) : 0 }.max() ?? 3600)
            result.append(Row(title: "At desk a day", color: Theme.seriesB,
                              value: { $0.hasDesk ? $0.desk / Double(max(1, $0.counted)) : nil }, top: deskTop,
                              text: { String(format: "%.1f h", $0 / 3600) }))
        }
        return result
    }

    var body: some View {
        let starts = self.starts
        VStack(alignment: .leading, spacing: 8) {
            Text("MONTH BY MONTH, PER DAY")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 10) {
                GridRow {
                    Text("")
                    ForEach(starts.indices, id: \.self) { i in
                        let current = year.isCurrent && i == year.months.count - 1
                        Text(MonthlyReview.shortName(starts[i]))
                            .font(.caption.weight(current ? .bold : .semibold))
                            .foregroundStyle(current ? Theme.accent : (i < year.months.count ? Color.secondary : Color.secondary.opacity(0.5)))
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(rows) { row in
                    GridRow {
                        Text(row.title)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(minWidth: 84, alignment: .leading)
                        ForEach(starts.indices, id: \.self) { i in
                            cell(row, i < year.months.count ? year.months[i] : nil, start: starts[i])
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    @ViewBuilder
    private func cell(_ row: Row, _ month: MonthSummary?, start: Date) -> some View {
        let value = month.flatMap { row.value($0) }
        let fraction = value.map { min(1, max(0, $0 / max(0.0001, row.top))) } ?? 0
        VStack(spacing: 3) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Theme.track.opacity(month == nil ? 0.2 : value == nil ? 0.4 : 1))
                RoundedRectangle(cornerRadius: 4)
                    .fill(row.color)
                    .frame(height: 28 * fraction)
            }
            .frame(height: 28)
            .frame(maxWidth: 40)
            Text(value.map { row.text($0) } ?? (month == nil ? " " : "–"))
                .font(.caption)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
        .help(helpText(row, month, start: start, value: value))
    }

    private func helpText(_ row: Row, _ month: MonthSummary?, start: Date, value: Double?) -> String {
        guard let month else { return "\(MonthlyReview.name(start)): still to come" }
        let name = MonthlyReview.name(month.start) + (month.isCurrent && month.counted < month.days.count ? " so far" : "")
        guard let value else { return "\(name): nothing recorded" }
        return "\(name): \(row.title.lowercased()) \(row.text(value))"
    }
}

// MARK: - "Save to Journal" on the "Your year" card

/// The year's "Save to Journal" row: what's in the Journal for this year, and the buttons.
struct YearlyJournalRow: View {
    var year: YearSummary
    @ObservedObject private var review = YearlyReview.shared
    /// Redraws when the Journal changes (an edit there changes the status).
    @ObservedObject private var store = AppStore.shared
    @State private var justSaved = false

    var body: some View {
        let status = review.status(year)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: icon(status))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(color(status))
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(status))
                        .font(.callout.weight(.medium))
                    Text(detail(status))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                buttons(status)
            }
            HStack(spacing: 16) {
                Toggle("Save the year by itself on 31 Dec", isOn: $review.autoSave)
                    .help("On 31 Dec at \(review.reviewTimeOfDay.formatted(date: .omitted, time: .shortened)), the year goes into the Journal without asking")
                Toggle("Include my mood", isOn: $review.includeMood)
                    .help("Keeps your mood lines, from the moods logged in the Journal")
                Spacer(minLength: 0)
            }
            .font(.callout)
            if review.autoSave, let last = review.journalLast {
                Text(last)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    // MARK: Words

    private func icon(_ status: WeeklyJournal.Status) -> String {
        switch status {
        case .notSaved: return "book.closed"
        case .saved: return "book.closed.fill"
        case .outdated: return "arrow.triangle.2.circlepath"
        case .edited: return "pencil.line"
        }
    }

    private func color(_ status: WeeklyJournal.Status) -> Color {
        switch status {
        case .saved: return Theme.good
        case .outdated: return Theme.accent
        default: return .secondary
        }
    }

    private func title(_ status: WeeklyJournal.Status) -> String {
        switch status {
        case .notSaved: return "Keep this year in your Journal"
        case .saved: return justSaved ? "Saved to the Journal" : "In your Journal"
        case .outdated: return "In your Journal, but the year has moved on"
        case .edited: return "Saved before, then changed in the Journal"
        }
    }

    private func detail(_ status: WeeklyJournal.Status) -> String {
        switch status {
        case .notSaved:
            return "Adds \(YearlyReview.name(year.start))'s numbers, months and highlights to \(WeeklyJournal.shared.dayPhrase(review.day(for: year))), under anything already written there."
        case .saved(let entry):
            return "On \(phrase(entry)), saved \(when(entry.at)). Saving again replaces it rather than adding a copy."
        case .outdated(let entry):
            return "On \(phrase(entry)), saved \(when(entry.at)). Update it to the numbers now."
        case .edited(let entry):
            return "The copy on \(phrase(entry)) was edited or deleted there, so it's left alone. Saving adds a fresh copy."
        }
    }

    private func phrase(_ entry: WeeklyJournal.Entry) -> String {
        guard let day = Day.date(fromKey: entry.day) else { return "the Journal" }
        return WeeklyJournal.shared.dayPhrase(day)
    }

    private func when(_ date: Date) -> String {
        Day.isSameDay(date, Date()) ? "today at \(date.formatted(date: .omitted, time: .shortened))"
            : date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute())
    }

    // MARK: Buttons

    @ViewBuilder
    private func buttons(_ status: WeeklyJournal.Status) -> some View {
        HStack(spacing: 8) {
            switch status {
            case .notSaved, .edited:
                Button {
                    save()
                } label: {
                    Label("Save to Journal", systemImage: "square.and.arrow.down")
                }
                .disabled(!year.hasAnything)
                .help(year.hasAnything ? "Add this year's summary to the Journal" : "Nothing was recorded this year")
            case .outdated(let entry):
                Button {
                    save()
                } label: {
                    Label("Update", systemImage: "arrow.triangle.2.circlepath")
                }
                .help("Replace the saved summary with this year's numbers now")
                openButton(entry)
                removeButton
            case .saved(let entry):
                openButton(entry)
                removeButton
            }
        }
    }

    private func openButton(_ entry: WeeklyJournal.Entry) -> some View {
        Button {
            if let day = Day.date(fromKey: entry.day) { WeeklyJournal.shared.open(day) }
        } label: {
            Label("Open Journal", systemImage: "book")
        }
        .help("Open the Journal on that day")
    }

    private var removeButton: some View {
        Button("Take it out") {
            review.remove(year)
            justSaved = false
        }
        .buttonStyle(.borderless)
        .help("Remove exactly what was added from the Journal; anything else you wrote stays")
    }

    private func save() {
        review.save(year)
        NSSound(named: "Pop")?.play()
        justSaved = true
    }
}

// MARK: - The notification's settings on the "Your year" card

/// "Tell me on 31 Dec at 6:00 pm", Sound, Try it and "Show this card all year round".
struct YearlyReviewSettings: View {
    @ObservedObject private var review = YearlyReview.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Toggle("Tell me when the year is ready, on 31 Dec at", isOn: $review.notify)
                DatePicker("Time", selection: Binding(get: { review.reviewTimeOfDay }, set: { review.reviewTimeOfDay = $0 }),
                           displayedComponents: .hourAndMinute)
                    .labelsHidden()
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
                .help("Show the notification now, with the year shown first on this card")
            }
            .font(.callout)
            Toggle("Show this card all year round (otherwise only in December and January)", isOn: $review.allYear)
                .font(.callout)
            // Switches for the area row and for Joey (Views/YearlyFocusAreas.swift).
            YearlyFocusAreasSwitch()
            // Switches for the area goals row and for Joey (Views/YearlyAreaGoals.swift).
            YearlyAreaGoalsSwitch()
            // Switch for the "On repeat" tile and month-by-month row (Views/YearlyOnRepeat.swift).
            YearlyOnRepeatSwitch()
            Text(footer)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: String {
        let next = review.nextDescription()
        if let last = review.last { return "\(next). \(last)" }
        return "\(next). Clicking it opens this card."
    }
}

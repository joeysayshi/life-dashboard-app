import SwiftUI
import AppKit

/// Joey compares months: a monthly version of the weekly review that Joey can read.
/// A "Your month" card on the Review screen (under "Your week") shows one calendar month: focus,
/// habits, tasks, mood and (if Tap In's desk time is on) time at your desk, compared with the same
/// days of the month before, the month and the five before it side by side (per day, so months of
/// different lengths compare fairly) and a few highlights. Joey reads the same numbers through his
/// get_month tool (Services/AssistantTools.swift), so "how did my month go?" or "how does this month
/// compare with the last few?" gets an answer from real numbers, typed, on the welcome screen or out
/// loud. The card has an "Ask Joey about this month" row that asks for you.
/// It reads the same data as the weekly review (AppStore and DeskTime); nothing goes online, and time
/// at your desk only goes to Joey when "Include time at your desk" is on (off by default). Tap In is
/// only read. Mac-only settings in UserDefaults (monthlyReview.*).
@MainActor
final class MonthlyReview: ObservableObject {
    static let shared = MonthlyReview()

    private enum K {
        static let on = "monthlyReview.on"
        static let joey = "monthlyReview.joey"
        static let desk = "monthlyReview.desk"
    }

    /// Show the "Your month" card on the Review screen.
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on) } }
    /// Joey can read the monthly review when you ask about your month.
    @Published var joeyCanRead: Bool { didSet { defaults.set(joeyCanRead, forKey: K.joey) } }
    /// Also tell Joey your time at the desk (from Tap In). Off by default.
    @Published var includeDesk: Bool { didSet { defaults.set(includeDesk, forKey: K.desk) } }

    private let defaults = UserDefaults.standard

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [K.on: true, K.joey: true, K.desk: false])
        isOn = d.bool(forKey: K.on)
        joeyCanRead = d.bool(forKey: K.joey)
        includeDesk = d.bool(forKey: K.desk)
    }

    // MARK: Months

    /// The 1st of the month that holds `date`.
    nonisolated static func monthStart(_ date: Date = Date()) -> Date {
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year, .month], from: date)) ?? Day.start(date)
    }

    /// The 1st of this month, or of a month before it.
    nonisolated static func monthStart(monthsBack: Int) -> Date {
        Calendar.current.date(byAdding: .month, value: -monthsBack, to: monthStart()) ?? monthStart()
    }

    nonisolated static func length(of start: Date) -> Int {
        Calendar.current.range(of: .day, in: .month, for: start)?.count ?? 30
    }

    /// On the 1st the new month is empty, so the card (and Joey) use last month instead.
    nonisolated static var opensOnLastMonth: Bool {
        Calendar.current.component(.day, from: Date()) == 1
    }

    /// "November 2026".
    nonisolated static func name(_ start: Date) -> String {
        start.formatted(.dateTime.month(.wide).year())
    }

    /// "Nov".
    nonisolated static func shortName(_ start: Date) -> String {
        start.formatted(.dateTime.month(.abbreviated))
    }

    /// How many months before this one `month` is.
    static func monthsBack(of month: MonthSummary) -> Int {
        max(0, Calendar.current.dateComponents([.month], from: month.start, to: monthStart()).month ?? 0)
    }

    /// What "my month" means when nothing else is said: this month, or last month on the 1st.
    var defaultMonthsBack: Int { Self.opensOnLastMonth ? 1 : 0 }

    // MARK: Numbers

    func summary(monthsBack: Int, dayLimit: Int? = nil) -> MonthSummary {
        summary(start: Self.monthStart(monthsBack: monthsBack), dayLimit: dayLimit)
    }

    /// The month starting on `start`. `dayLimit` counts only its first few days (to compare like with like).
    func summary(start: Date, dayLimit: Int? = nil) -> MonthSummary {
        let store = AppStore.shared
        let goal = FocusGoal.shared
        let desk = DeskTime.shared
        let length = Self.length(of: start)
        let days = (0..<length).map { Day.adding($0, to: start) }
        let today = Day.start()
        var counted = days.filter { $0 <= today }.count
        if let dayLimit { counted = min(counted, dayLimit) }

        var s = MonthSummary(start: start, days: days, counted: counted)
        s.isCurrent = Day.isSameDay(start, Self.monthStart())
        s.goalIsOn = goal.isOn
        s.deskIsOn = desk.isOn && TapIn.shared.isOn

        var lines: [UUID: WeekSummary.HabitLine] = [:]
        for i in 0..<counted {
            let day = days[i]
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
            let log = store.log(day)
            if let mood = log.mood { s.moods.append(mood) }
            if let sleep = log.sleepHours { s.sleeps.append(sleep) }
            if s.deskIsOn {
                let totals = desk.totals(on: day)
                s.deskByDay[i] = totals.home
                s.awayTotal += totals.away
            }
            if goal.isOn, goal.isGoalDay(day) {
                s.goalDays += 1
                if goal.met(on: day) { s.goalMet += 1 }
            }
        }
        s.habits = lines.values.sorted { $0.rate == $1.rate ? $0.done > $1.done : $0.rate > $1.rate }
        return s
    }

    /// The same days of the month before, to compare with.
    func previous(_ month: MonthSummary) -> MonthSummary {
        let start = Calendar.current.date(byAdding: .month, value: -1, to: month.start) ?? Day.adding(-30, to: month.start)
        return summary(start: start, dayLimit: max(1, month.counted))
    }

    /// `month` and the months before it, oldest first, for "months side by side".
    func history(endingAt month: MonthSummary, count: Int = 6) -> [MonthSummary] {
        (0..<count).reversed().map { back -> MonthSummary in
            if back == 0 { return month }
            let start = Calendar.current.date(byAdding: .month, value: -back, to: month.start) ?? month.start
            return summary(start: start)
        }
    }

    // MARK: Words

    /// "1 h 10 min more than last month", for the tiles.
    static func change(_ now: Double, _ before: Double, describe: (Double) -> String, steady: Double) -> (text: String, up: Bool?)? {
        let difference = now - before
        if abs(difference) < steady { return ("About the same as last month", nil) }
        return ("\(describe(abs(difference))) \(difference > 0 ? "more" : "less") than last month", difference > 0)
    }

    /// A few short, true things about the month, with a symbol and colour each.
    func highlights(_ s: MonthSummary) -> [WeekSummary.Highlight] {
        var result: [WeekSummary.Highlight] = []
        let indices = Array(0..<s.counted)
        let dayName: (Int) -> String = { s.days[$0].formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }

        if let best = indices.max(by: { s.focusByDay[$0] < s.focusByDay[$1] }), s.focusByDay[best] > 0 {
            result.append(.init(symbol: "timer", color: Theme.accent,
                                text: "Best focus day: \(dayName(best)), \(FocusGoal.text(s.focusByDay[best]))"))
        }
        let weeks = s.weeks
        if weeks.count >= 2, let bestWeek = weeks.max(by: { s.focus(in: $0) < s.focus(in: $1) }), s.focus(in: bestWeek) > 0 {
            result.append(.init(symbol: "chart.bar.fill", color: Theme.accent,
                                text: "Best week for focus: \(s.weekText(bestWeek)), \(FocusGoal.text(s.focus(in: bestWeek)))"))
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
        if let slipped = s.habits.filter({ $0.due >= 4 && $0.rate < 0.6 }).min(by: { $0.rate < $1.rate }),
           slipped.habit.id != s.habits.first?.habit.id {
            result.append(.init(symbol: "arrow.uturn.down", color: Theme.warn,
                                text: "Slipped: \(slipped.habit.name), \(slipped.done) of \(slipped.due)"))
        }
        if let busiest = indices.max(by: { s.tasksByDay[$0] < s.tasksByDay[$1] }), s.tasksByDay[busiest] >= 3 {
            result.append(.init(symbol: "checklist", color: Theme.seriesA,
                                text: "Most tasks: \(dayName(busiest)), \(s.tasksByDay[busiest]) finished"))
        }
        if let mood = s.moodAverage {
            result.append(.init(symbol: "face.smiling", color: Theme.ember,
                                text: "Mood: mostly \(Mood.name(Int(mood.rounded()))) (\(s.moods.count) \(s.moods.count == 1 ? "day" : "days") logged)"))
        }
        return result
    }

    /// One sentence for the top of the card.
    func sentence(_ s: MonthSummary) -> String {
        var parts = ["\(FocusGoal.text(s.focus)) of focus"]
        if let rate = s.habitRate { parts.append("\(Int((rate * 100).rounded()))% of habits kept") }
        parts.append("\(s.tasks) \(s.tasks == 1 ? "task" : "tasks") finished")
        if s.hasDesk { parts.append("\(DeskTime.text(s.desk)) at your desk") }
        let joined = ListFormatter.localizedString(byJoining: parts)
        return joined.prefix(1).uppercased() + joined.dropFirst() + "."
    }

    /// The whole month as plain text (Copy as text).
    func text(_ s: MonthSummary) -> String {
        let soFar = s.isCurrent && s.counted < s.days.count ? " (so far, \(s.counted) of \(s.days.count) days)" : ""
        var lines = [Self.name(s.start) + soFar]
        lines.append("Focus: \(FocusGoal.text(s.focus)) in \(s.sessions) \(s.sessions == 1 ? "session" : "sessions") (\(FocusGoal.text(Int(s.focusPerDay.rounded()))) a day)")
        if let rate = s.habitRate {
            lines.append("Habits: \(Int((rate * 100).rounded()))% kept (\(s.habitsDone) of \(s.habitsDue))")
        }
        lines.append("Tasks: \(s.tasks) finished (\(String(format: "%.1f", s.tasksPerDay)) a day)")
        if let goalLine = MonthlyFocusGoal.textLine(s) { lines.append(goalLine) }
        if let areaLine = MonthlyFocusAreas.textLine(s) { lines.append(areaLine) }
        if let goalsLine = MonthlyAreaGoals.textLine(s) { lines.append(goalsLine) }
        // The month's most replayed focus song (Views/MonthlyOnRepeat.swift)
        if let repeatLine = MonthlyOnRepeat.textLine(s) { lines.append(repeatLine) }
        if let sleep = s.sleepAverage { lines.append("Sleep: \(String(format: "%.1f", sleep)) h a night on average") }
        if s.hasDesk { lines.append("At your desk: \(DeskTime.text(s.desk)), away \(DeskTime.text(s.awayTotal))") }
        for h in highlights(s) { lines.append("• " + h.text) }
        return lines.joined(separator: "\n")
    }

    // MARK: What Joey reads

    /// The month in plain text for Joey (the get_month tool). `monthsBack` nil means the usual month.
    func report(monthsBack asked: Int?) -> String {
        guard joeyCanRead else {
            return "The user has switched off Joey reading the monthly review (Review screen, \"Your month\" card, \"Joey can read your months\"). Say so, and that get_review can still give simple totals for the last N days if they want."
        }
        let back = min(24, max(0, asked ?? defaultMonthsBack))
        let month = summary(monthsBack: back)
        let before = previous(month)
        let desk = includeDesk && month.hasDesk
        let pct: (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }
        let one: (Double) -> String = { String(format: "%.1f", $0) }

        var lines: [String] = []
        let which = back == 0 ? "This month" : back == 1 ? "Last month" : "The month \(back) months ago"
        let state: String
        if month.isCurrent {
            state = month.counted >= month.days.count
                ? "today is the last day"
                : "\(month.counted) of \(month.days.count) days so far, today is \(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))"
        } else {
            state = "finished"
        }
        lines.append("\(which), \(Self.name(month.start)) (\(state)).")

        // Totals
        var totals = ["focus \(FocusGoal.text(month.focus)) in \(month.sessions) \(month.sessions == 1 ? "session" : "sessions") (\(FocusGoal.text(Int(month.focusPerDay.rounded()))) a day)"]
        if let rate = month.habitRate {
            totals.append("habits kept \(pct(rate)) (\(month.habitsDone) of \(month.habitsDue) due)")
        } else {
            totals.append("no habits were due")
        }
        totals.append("\(month.tasks) \(month.tasks == 1 ? "task" : "tasks") finished (\(one(month.tasksPerDay)) a day)")
        if let mood = month.moodAverage { totals.append("average mood \(one(mood))/5 over \(month.moods.count) logged days") }
        if let sleep = month.sleepAverage { totals.append("average sleep \(one(sleep)) h") }
        if desk { totals.append("\(DeskTime.text(month.desk)) at the desk (tapped in), \(DeskTime.text(month.awayTotal)) away") }
        lines.append("Totals: " + totals.joined(separator: ", ") + ".")

        // Compared with the same days of the month before
        if before.hasAnything {
            var compare: [String] = []
            let focusDiff = month.focus - before.focus
            compare.append(focusDiff == 0 ? "focus the same" : "focus \(FocusGoal.text(abs(focusDiff))) \(focusDiff > 0 ? "more" : "less") (\(FocusGoal.text(before.focus)) before)")
            if let now = month.habitRate, let then = before.habitRate {
                let points = Int(((now - then) * 100).rounded())
                compare.append(points == 0 ? "habits the same" : "habits \(abs(points)) points \(points > 0 ? "up" : "down") (\(pct(then)) before)")
            }
            let taskDiff = month.tasks - before.tasks
            compare.append(taskDiff == 0 ? "tasks the same" : "\(abs(taskDiff)) \(taskDiff > 0 ? "more" : "fewer") tasks (\(before.tasks) before)")
            if let now = month.moodAverage, let then = before.moodAverage {
                compare.append("mood \(one(now)) vs \(one(then))")
            }
            if desk, before.hasDesk {
                let diff = month.desk - before.desk
                compare.append("desk time \(DeskTime.text(abs(diff))) \(diff >= 0 ? "more" : "less")")
            }
            lines.append("Compared with the first \(max(1, month.counted)) \(month.counted == 1 ? "day" : "days") of \(Self.name(before.start)): " + compare.joined(separator: ", ") + ".")
        } else {
            lines.append("Nothing was recorded in \(Self.name(before.start)), so there's no month before to compare with.")
        }

        // Months side by side, per day
        lines.append("Month by month (per day, so months of different lengths and a month still going compare fairly):")
        for m in history(endingAt: month) {
            let label = Self.name(m.start) + (m.isCurrent && m.counted < m.days.count ? " (so far)" : "")
            guard m.hasAnything else {
                lines.append("- \(label): nothing recorded")
                continue
            }
            var parts = ["focus \(FocusGoal.text(Int(m.focusPerDay.rounded()))) a day (\(FocusGoal.text(m.focus)) total)"]
            if let rate = m.habitRate { parts.append("habits \(pct(rate))") }
            parts.append("\(one(m.tasksPerDay)) tasks a day (\(m.tasks) total)")
            if let mood = m.moodAverage { parts.append("mood \(one(mood))/5") }
            if let sleep = m.sleepAverage { parts.append("sleep \(one(sleep)) h") }
            if m.goalIsOn, m.goalDays > 0 { parts.append("focus goal \(m.goalMet)/\(m.goalDays) days") }
            if desk, m.hasDesk { parts.append("desk \(one(m.desk / Double(max(1, m.counted)) / 3600)) h a day") }
            lines.append("- \(label): " + parts.joined(separator: ", "))
        }

        // Week by week
        let weeks = month.weeks
        if weeks.count >= 2 {
            lines.append("Week by week (weeks run Monday to Sunday, cut at the month's edges):")
            for range in weeks {
                var parts = ["focus \(FocusGoal.text(month.focus(in: range)))"]
                let due = month.habitsDue(in: range)
                if due > 0 { parts.append("habits \(month.habitsDone(in: range))/\(due)") }
                parts.append("\(month.tasks(in: range)) tasks")
                lines.append("- \(month.weekText(range)): " + parts.joined(separator: ", "))
            }
        }

        // Habits one by one, with last month's same days
        if !month.habits.isEmpty {
            let earlier = Dictionary(uniqueKeysWithValues: before.habits.map { ($0.habit.id, $0) })
            let each = month.habits.map { line -> String in
                var text = "\(line.habit.name) \(line.done) of \(line.due)"
                if let then = earlier[line.habit.id], then.due > 0 { text += " (was \(then.done) of \(then.due))" }
                return text
            }
            lines.append("Habits: " + each.joined(separator: "; ") + ".")
        }

        if month.goalIsOn, month.goalDays > 0 {
            lines.append("Daily focus goal reached on \(month.goalMet) of \(month.goalDays) goal days.")
        }
        if let streak = MonthlyFocusGoal.joeyLine(month) { lines.append(streak) }
        // Where the focus went, by life area, and week by week (Views/MonthlyFocusAreas.swift)
        if let areas = MonthlyFocusAreas.joeyLine(month, before: before) { lines.append(areas) }
        // The weekly area goals, week by week through the month (Views/MonthlyAreaGoals.swift)
        if let areaGoals = MonthlyAreaGoals.joeyLine(month) { lines.append(areaGoals) }
        // The month's most replayed focus song (Views/MonthlyOnRepeat.swift)
        if let onRepeat = MonthlyOnRepeat.joeyLine(month) { lines.append(onRepeat) }

        let highlights = self.highlights(month).map(\.text)
        if !highlights.isEmpty { lines.append("Highlights: " + highlights.joined(separator: "; ") + ".") }

        if !desk {
            lines.append("(Time at the desk isn't shared with Joey; the user can switch it on on the Review screen's \"Your month\" card.)")
        }
        lines.append("Answer from these numbers only: a short, friendly overview of the month first, then how it compares with last month and the months before (what's improving, what's slipping, using the per-day figures), and one thing to try next month. Don't invent numbers. If the month isn't over, say it's so far.")
        return lines.joined(separator: "\n")
    }

    /// The question the card asks for you.
    static func question(monthsBack: Int, start: Date, compare: Bool) -> String {
        if compare {
            switch monthsBack {
            case 0: return "How does this month compare with the last few months?"
            case 1: return "How did last month compare with the months before it?"
            default: return "How did \(name(start)) compare with the months before it? (\(monthsBack) months ago)"
            }
        }
        switch monthsBack {
        case 0: return "How did my month go?"
        case 1: return "How did last month go?"
        default: return "How did \(name(start)) go? (\(monthsBack) months ago)"
        }
    }
}

// MARK: - One month's numbers

struct MonthSummary {
    var start: Date
    /// Every day of the month, the 1st first.
    var days: [Date]
    /// How many of them have started (all of them for a past month).
    var counted: Int
    var isCurrent = false
    var goalIsOn = false
    var deskIsOn = false

    var focusByDay: [Int]
    var sessions = 0
    var habitsDoneByDay: [Int]
    var habitsDueByDay: [Int]
    var tasksByDay: [Int]
    /// Seconds at home (tapped in) each day.
    var deskByDay: [Double]
    var awayTotal: Double = 0
    var moods: [Int] = []
    var sleeps: [Double] = []
    var goalMet = 0
    var goalDays = 0
    var habits: [WeekSummary.HabitLine] = []

    init(start: Date, days: [Date], counted: Int) {
        self.start = start
        self.days = days
        self.counted = counted
        focusByDay = Array(repeating: 0, count: days.count)
        habitsDoneByDay = Array(repeating: 0, count: days.count)
        habitsDueByDay = Array(repeating: 0, count: days.count)
        tasksByDay = Array(repeating: 0, count: days.count)
        deskByDay = Array(repeating: 0, count: days.count)
    }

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

    private var countedDays: Double { Double(max(1, counted)) }
    var focusPerDay: Double { Double(focus) / countedDays }
    var tasksPerDay: Double { Double(tasks) / countedDays }
    var moodAverage: Double? { moods.isEmpty ? nil : Double(moods.reduce(0, +)) / Double(moods.count) }
    var sleepAverage: Double? { sleeps.isEmpty ? nil : sleeps.reduce(0, +) / Double(sleeps.count) }
    /// Anything at all was recorded (months before Life Dashboard was used show as empty).
    var hasAnything: Bool { focus > 0 || habitsDone > 0 || tasks > 0 || !moods.isEmpty }

    /// Monday-to-Sunday weeks inside the month (cut at its edges), as day positions, started days only.
    var weeks: [Range<Int>] {
        guard counted > 0 else { return [] }
        var result: [Range<Int>] = []
        var begin = 0
        for i in 1..<max(1, counted) where Day.weekday(days[i]) == 2 {
            result.append(begin..<i)
            begin = i
        }
        result.append(begin..<counted)
        return result
    }

    func focus(in range: Range<Int>) -> Int { range.reduce(0) { $0 + focusByDay[$1] } }
    func tasks(in range: Range<Int>) -> Int { range.reduce(0) { $0 + tasksByDay[$1] } }
    func habitsDone(in range: Range<Int>) -> Int { range.reduce(0) { $0 + habitsDoneByDay[$1] } }
    func habitsDue(in range: Range<Int>) -> Int { range.reduce(0) { $0 + habitsDueByDay[$1] } }

    /// "3–9 Nov", or "1 Nov" for a one-day week.
    func weekText(_ range: Range<Int>) -> String {
        let first = days[range.lowerBound]
        let last = days[max(range.lowerBound, range.upperBound - 1)]
        if range.count <= 1 { return first.formatted(.dateTime.day().month(.abbreviated)) }
        return first.formatted(.dateTime.day()) + "–" + last.formatted(.dateTime.day().month(.abbreviated))
    }
}

// MARK: - Review screen

/// "Your month" on the Review screen, under "Your week".
struct MonthlyReviewCard: View {
    @ObservedObject private var review = MonthlyReview.shared
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var desk = DeskTime.shared
    @State private var monthsBack = MonthlyReview.opensOnLastMonth ? 1 : 0
    @State private var copied = false

    var body: some View {
        Panel("Your month") {
            HStack(spacing: 10) {
                if review.isOn { monthPicker }
                Toggle("Monthly review", isOn: $review.isOn)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .help("The month at a glance here, compared with the months before")
            }
        } content: {
            if review.isOn {
                let month = review.summary(monthsBack: monthsBack)
                let before = review.previous(month)
                content(month, before)
            } else {
                Text("Off. Switch it on for your month at a glance here (focus, habits, tasks and mood), side by side with the months before.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Pieces

    private var monthPicker: some View {
        HStack(spacing: 4) {
            Button {
                monthsBack = min(24, monthsBack + 1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.borderless)
            .help("The month before")
            Text(MonthlyReview.name(MonthlyReview.monthStart(monthsBack: monthsBack)))
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .frame(minWidth: 110)
            Button {
                monthsBack = max(0, monthsBack - 1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.borderless)
            .disabled(monthsBack == 0)
            .help("The month after")
            if monthsBack > 0 {
                Button("This month") { monthsBack = 0 }
                    .controlSize(.small)
            }
        }
    }

    private func headline(_ month: MonthSummary) -> String {
        if month.isCurrent {
            if month.counted <= 1 { return "This month so far: just today" }
            if month.counted >= month.days.count { return "Last day of \(MonthlyReview.name(month.start))" }
            return "This month so far, \(month.counted) of \(month.days.count) days"
        }
        if monthsBack == 1 { return "Last month, \(MonthlyReview.name(month.start))" }
        return MonthlyReview.name(month.start)
    }

    @ViewBuilder
    private func content(_ month: MonthSummary, _ before: MonthSummary) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent))
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline(month))
                        .font(.body.weight(.semibold))
                    Text(review.sentence(month))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            tiles(month, before)

            MonthsSideBySide(months: review.history(endingAt: month), showDesk: month.hasDesk)

            // Grouped so the card stays within SwiftUI's ten-views-per-stack limit.
            Group {
                // The daily focus goal for the month and the streak (Views/MonthlyFocusGoal.swift).
                MonthlyFocusGoalRow(month: month, before: before)

                // Where the month's focus went, by life area (Views/MonthlyFocusAreas.swift).
                MonthlyFocusAreasRow(month: month, before: before)

                // The weekly area goals, week by week through the month (Views/MonthlyAreaGoals.swift).
                MonthlyAreaGoalsRow(month: month)
            }

            let highlights = review.highlights(month)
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

            // Save to Journal: keeps the month in the Journal (Views/MonthlyWrapUp.swift).
            MonthlyJournalRow(month: month)

            // Ask Joey about this month: Joey answers from these numbers (get_month).
            MonthlyAskRow(month: month)

            // The notification on the 1st: switch, time, sound and Try it (Views/MonthlyWrapUp.swift).
            MonthlyWrapUpSettings()

            Group {
                // Switch for the focus goal row above (Views/MonthlyFocusGoal.swift).
                MonthlyFocusGoalSwitch()

                // Switches for the area row above and for Joey (Views/MonthlyFocusAreas.swift).
                MonthlyFocusAreasSwitch()

                // Switches for the area goals row above and for Joey (Views/MonthlyAreaGoals.swift).
                MonthlyAreaGoalsSwitch()

                // Switch for the "On repeat" tile (Views/MonthlyOnRepeat.swift).
                MonthlyOnRepeatSwitch()
            }

            HStack(spacing: 12) {
                Text("Months run from the 1st; changes are compared with the same days of the month before. Settings stay on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button {
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.setString(review.text(month), forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy as text", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .help("Copy this month's numbers and highlights, to paste into a note or the Journal")
            }
        }
    }

    private func tiles(_ month: MonthSummary, _ before: MonthSummary) -> some View {
        let compare = before.hasAnything
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: Theme.gap, alignment: .top)],
                         alignment: .leading, spacing: Theme.gap) {
            MonthStatTile(label: "Focus time", value: FocusGoal.text(month.focus),
                          detail: "\(FocusGoal.text(Int(month.focusPerDay.rounded()))) a day",
                          change: compare ? MonthlyReview.change(Double(month.focus), Double(before.focus),
                                                                 describe: { FocusGoal.text(Int($0)) }, steady: 30) : nil)
            // The month's most replayed focus song, hidden when none played twice (Views/MonthlyOnRepeat.swift).
            MonthlyOnRepeatTile(month: month)
            MonthStatTile(label: "Habits kept",
                          value: month.habitRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "–",
                          detail: month.habitsDue == 0 ? "None due" : "\(month.habitsDone) of \(month.habitsDue)",
                          change: compare ? habitChange(month, before) : nil)
            MonthStatTile(label: "Tasks finished", value: "\(month.tasks)",
                          detail: String(format: "%.1f a day", month.tasksPerDay),
                          change: compare ? MonthlyReview.change(Double(month.tasks), Double(before.tasks),
                                                                 describe: { "\(Int($0))" }, steady: 2) : nil)
            if let mood = month.moodAverage {
                MonthStatTile(label: "Mood", value: String(format: "%.1f", mood),
                              detail: "\(Mood.name(Int(mood.rounded()))), \(month.moods.count) \(month.moods.count == 1 ? "day" : "days")",
                              change: moodChange(mood, before.moodAverage))
            }
            if month.hasDesk {
                MonthStatTile(label: "At your desk", value: DeskTime.text(month.desk),
                              detail: "Away \(DeskTime.text(month.awayTotal))",
                              change: before.hasDesk ? MonthlyReview.change(month.desk, before.desk,
                                                                            describe: { DeskTime.text($0) }, steady: 3600) : nil,
                              neutral: true)
            }
        }
    }

    private func habitChange(_ month: MonthSummary, _ before: MonthSummary) -> (text: String, up: Bool?)? {
        guard let now = month.habitRate, let then = before.habitRate else { return nil }
        let points = Int(((now - then) * 100).rounded())
        if abs(points) < 3 { return ("About the same as last month", nil) }
        return ("\(abs(points)) points \(points > 0 ? "up" : "down") on last month", points > 0)
    }

    private func moodChange(_ now: Double, _ before: Double?) -> (text: String, up: Bool?)? {
        guard let before else { return nil }
        let difference = now - before
        if abs(difference) < 0.2 { return ("About the same as last month", nil) }
        return ("\(String(format: "%.1f", abs(difference))) \(difference > 0 ? "higher" : "lower") than last month", difference > 0)
    }
}

/// A tile like StatTile with a coloured "compared with last month" line.
private struct MonthStatTile: View {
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

/// The month on screen and the five before it, side by side: a little bar per month, per day
/// (focus a day, habits kept, tasks a day, mood and desk time), so months compare fairly.
private struct MonthsSideBySide: View {
    var months: [MonthSummary]
    var showDesk: Bool

    private struct Row: Identifiable {
        var title: String
        var color: Color
        var value: (MonthSummary) -> Double?
        var top: Double
        var text: (Double) -> String
        var id: String { title }
    }

    private var rows: [Row] {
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
        VStack(alignment: .leading, spacing: 8) {
            Text("MONTHS SIDE BY SIDE, PER DAY")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 10) {
                GridRow {
                    Text("")
                    ForEach(months.indices, id: \.self) { i in
                        Text(MonthlyReview.shortName(months[i].start))
                            .font(.caption.weight(i == months.count - 1 ? .bold : .semibold))
                            .foregroundStyle(i == months.count - 1 ? Theme.accent : .secondary)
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
                        ForEach(months.indices, id: \.self) { i in
                            cell(row, months[i])
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    @ViewBuilder
    private func cell(_ row: Row, _ month: MonthSummary) -> some View {
        let value = row.value(month)
        let fraction = value.map { min(1, max(0, $0 / max(0.0001, row.top))) } ?? 0
        VStack(spacing: 3) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Theme.track.opacity(value == nil ? 0.4 : 1))
                RoundedRectangle(cornerRadius: 4)
                    .fill(row.color)
                    .frame(height: 28 * fraction)
            }
            .frame(height: 28)
            .frame(maxWidth: 46)
            Text(value.map { row.text($0) } ?? "–")
                .font(.caption)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .help(helpText(row, month, value))
    }

    private func helpText(_ row: Row, _ month: MonthSummary, _ value: Double?) -> String {
        let name = MonthlyReview.name(month.start) + (month.isCurrent && month.counted < month.days.count ? " so far" : "")
        guard let value else { return "\(name): nothing recorded" }
        return "\(name): \(row.title.lowercased()) \(row.text(value))"
    }
}

// MARK: - Ask Joey row

/// "Ask Joey about this month": one click asks Joey (how did it go, or how it compares with the
/// months before), and his answer shows here under the month.
struct MonthlyAskRow: View {
    var month: MonthSummary
    @ObservedObject private var review = MonthlyReview.shared
    @ObservedObject private var joey = Assistant.shared
    @ObservedObject private var store = AppStore.shared
    /// The question asked from here (its chat line), so only that answer shows.
    @State private var asked: UUID?
    @State private var askedMonth: Date?
    @State private var busy = false
    @State private var copied = false

    private var monthsBack: Int { MonthlyReview.monthsBack(of: month) }

    private var thread: [ChatLine] {
        guard let asked, let askedMonth, Day.isSameDay(askedMonth, month.start),
              let index = store.data.chat.firstIndex(where: { $0.id == asked }) else { return [] }
        return Array(store.data.chat[index...])
    }

    private var answer: ChatLine? { thread.dropFirst().last(where: { $0.role == .joey }) }
    private var waiting: Bool { !thread.isEmpty && joey.isBusy && answer == nil }

    private var monthWords: String {
        monthsBack == 0 ? "this month" : monthsBack == 1 ? "last month" : MonthlyReview.name(month.start)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(review.joeyCanRead ? Theme.accent : Color.secondary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask Joey about \(monthWords)")
                        .font(.callout.weight(.medium))
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                askButton(compare: false, title: answer == nil ? "Ask Joey" : "Ask again", symbol: "sparkles")
                askButton(compare: true, title: "Compare months", symbol: "chart.bar.xaxis")
            }

            if waiting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(joey.activity.isEmpty ? "Thinking" : joey.activity)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Stop") { joey.stop() }
                        .controlSize(.small)
                }
                if joey.approval != nil {
                    Text("Joey is asking before he does something. Open Joey to answer.")
                        .font(.caption)
                        .foregroundStyle(Theme.ember)
                }
            } else if let answer {
                Text(answer.text)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accent.opacity(0.08)))
                HStack(spacing: 10) {
                    Button {
                        let board = NSPasteboard.general
                        board.clearContents()
                        board.setString(answer.text, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    } label: {
                        Label(copied ? "Copied" : "Copy answer", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    Button {
                        Task { await VoiceOutput.shared.speak(answer.text) }
                    } label: {
                        Label("Read it to me", systemImage: "speaker.wave.2")
                    }
                    Button {
                        Router.shared.pane = .joey
                        TapIn.openMainWindow()
                    } label: {
                        Label("Carry on with Joey", systemImage: "arrow.up.forward.app")
                    }
                    .help("Opens Joey with this conversation, for follow-up questions")
                    Spacer(minLength: 0)
                    Button("Clear") { asked = nil; askedMonth = nil }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
                .controlSize(.small)
            }

            if busy {
                Text("Joey is busy with something else. Try again when he's finished.")
                    .font(.caption)
                    .foregroundStyle(Theme.warn)
            }

            HStack(spacing: 16) {
                Toggle("Joey can read your months", isOn: $review.joeyCanRead)
                    .help("When you ask Joey how your month went or to compare months (here, typed, or out loud), he reads this card's numbers")
                Toggle("Include time at your desk", isOn: $review.includeDesk)
                    .disabled(!review.joeyCanRead)
                    .help("Also tells Joey your time at the desk, from Tap In. Off unless you switch it on.")
                Spacer(minLength: 0)
            }
            .font(.callout)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
        .animation(.easeOut(duration: 0.2), value: answer?.id)
    }

    private var detail: String {
        guard review.joeyCanRead else { return "Off. Joey won't read the monthly review; switch \"Joey can read your months\" on below." }
        return "Joey answers from these numbers and the months before: what's improving, what's slipping and one thing to try next month. You can also just ask him \"how did my month go?\" anywhere, or out loud."
    }

    private func askButton(compare: Bool, title: String, symbol: String) -> some View {
        let question = MonthlyReview.question(monthsBack: monthsBack, start: month.start, compare: compare)
        return Button {
            busy = false
            if let id = WeeklyAsk.shared.ask(question) {
                asked = id
                askedMonth = month.start
            } else {
                busy = true
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    busy = false
                }
            }
        } label: {
            Label(title, systemImage: symbol)
        }
        .disabled(!review.joeyCanRead || waiting)
        .help("Asks Joey \"\(question)\" and shows his answer here")
    }
}

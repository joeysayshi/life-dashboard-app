import SwiftUI

/// Focus goal in the weekly review: a row on the Review screen's "Your week" card (under the day
/// grid) with the daily focus goal for that week: goal days reached out of those due, a mark for
/// each day Monday to Sunday, how it compares with the same days of the week before, and the
/// streak (where it stood when the week began and where it stands at the end, or now).
/// It reads the same numbers as the Focus screen (FocusGoal: logged blocks plus the one running
/// now, today's goal and goal days) with the same streak rule: days without a goal are skipped and
/// an unfinished today doesn't break the run. The same line goes into "Copy as text", the Journal
/// and what Joey reads about the week.
/// Mac-only setting in UserDefaults (weeklyReview.focusGoal, on by default); nothing goes online.
@MainActor
enum WeeklyFocusGoal {
    static let key = "weeklyReview.focusGoal"

    /// Show the row on the "Your week" card.
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// What one day of the week was for the goal.
    enum DayState {
        case noGoal, met, missed, pending, future
    }

    struct Info {
        var met: Int
        var due: Int
        var days: [DayState]
        /// The streak as it stood the evening before the week began.
        var streakAtStart: Int
        /// The streak at the end of the week (or now, for the week still going).
        var streakAtEnd: Int
        /// The longest run of goal days reached inside this week.
        var bestInWeek: Int
    }

    /// The goal for one week, or nil when the daily focus goal is off or has no goal days.
    static func info(_ week: WeekSummary) -> Info? {
        let goal = FocusGoal.shared
        guard goal.isOn, goal.minutes > 0, !goal.days.isEmpty else { return nil }
        let today = Day.start()
        var states: [DayState] = []
        var met = 0
        var due = 0
        var run = 0
        var best = 0
        for (i, day) in week.days.enumerated() {
            guard goal.isGoalDay(day) else {
                states.append(i >= week.counted ? .future : .noGoal)
                continue
            }
            if i >= week.counted {
                states.append(.future)
            } else if goal.met(on: day) {
                states.append(.met)
                met += 1
                due += 1
                run += 1
                best = max(best, run)
            } else if Day.isSameDay(day, today) {
                // Today isn't over: not counted as missed yet (same as the streak).
                states.append(.pending)
            } else {
                states.append(.missed)
                due += 1
                run = 0
            }
        }
        let lastDay = week.days[max(0, min(6, week.counted - 1))]
        return Info(met: met, due: due, days: states,
                    streakAtStart: streak(through: Day.adding(-1, to: week.start)),
                    streakAtEnd: week.counted == 0 ? 0 : streak(through: lastDay),
                    bestInWeek: best)
    }

    /// Goal days in a row the goal was reached, ending on `date` (today only counts once reached).
    static func streak(through date: Date) -> Int {
        let goal = FocusGoal.shared
        guard !goal.days.isEmpty, goal.minutes > 0 else { return 0 }
        var day = Day.start(date)
        if Day.isSameDay(day, Date()) && !goal.met(on: day) { day = Day.adding(-1, to: day) }
        var count = 0
        for _ in 0..<400 {
            if goal.isGoalDay(day) {
                if goal.met(on: day) { count += 1 } else { break }
            }
            day = Day.adding(-1, to: day)
        }
        return count
    }

    /// "Started the week on 2, up to 6", in a few words.
    static func streakDetail(_ info: Info, isCurrent: Bool) -> String {
        let start = info.streakAtStart
        let end = info.streakAtEnd
        if end == 0 && start == 0 { return isCurrent ? "No streak going yet this week" : "No streak this week" }
        if end == 0 { return "A \(days(start)) streak ended this week" }
        if start == 0 { return "Started this week" }
        if end > start { return "Up from \(start) when the week began" }
        if end == start { return "Same as when the week began" }
        // The run broke and a new one began inside the week.
        return "The \(days(start)) streak ended; this one started this week"
    }

    static func days(_ n: Int) -> String { n == 1 ? "1-day" : "\(n)-day" }

    /// "1 more goal day than last week", or nil when there's nothing to compare.
    static func change(_ info: Info, before: Info?) -> (text: String, up: Bool?)? {
        guard let before, before.due > 0 || info.due > 0 else { return nil }
        let diff = info.met - before.met
        if diff == 0 { return ("Same as last week (\(before.met) of \(before.due))", nil) }
        return ("\(abs(diff)) \(abs(diff) == 1 ? "goal day" : "goal days") \(diff > 0 ? "more" : "fewer") than last week", diff > 0)
    }

    /// One line for "Copy as text" and the Journal.
    static func textLine(_ week: WeekSummary) -> String? {
        guard isOn, let info = info(week), info.due > 0 || info.streakAtEnd > 0 else { return nil }
        var line = "Focus goal (\(FocusGoal.text(FocusGoal.shared.minutes)) a day): reached on \(info.met) of \(info.due) goal days"
        line += week.isCurrent ? ", streak now \(info.streakAtEnd)" : ", streak \(info.streakAtEnd) at the end of the week"
        line += " (\(info.streakAtStart) when it began)"
        return line
    }

    /// The streak for Joey (Views/WeeklyAsk.swift), whatever the row's switch says.
    static func joeyLine(_ week: WeekSummary) -> String? {
        guard let info = info(week) else { return nil }
        let now = week.isCurrent ? "is now" : "was at the end of that week"
        var line = "Focus goal streak (goal days in a row the goal was reached): \(info.streakAtStart) when the week began, \(info.streakAtEnd) \(now); longest run inside the week \(info.bestInWeek)."
        if let best = FocusStreak.shared.records().best { line += " Best streak ever: \(best.length)." }
        return line
    }
}

// MARK: - The row on the card

/// The focus goal for the week on the "Your week" card: goal days, a mark per day, the streak.
struct WeeklyFocusGoalRow: View {
    var week: WeekSummary
    var before: WeekSummary
    @AppStorage(WeeklyFocusGoal.key) private var isOn = true
    /// Ticks every 20 s, so a running focus block fills today's mark when the goal is reached.
    @ObservedObject private var goal = FocusGoal.shared

    var body: some View {
        if isOn, let info = WeeklyFocusGoal.info(week) {
            content(info, change: WeeklyFocusGoal.change(info, before: WeeklyFocusGoal.info(before)))
        }
    }

    private func content(_ info: Info, change: (text: String, up: Bool?)?) -> some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: info.due > 0 && info.met == info.due ? "target" : "scope")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(info.due > 0 && info.met == info.due ? Theme.good : Theme.accent)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.secondary.opacity(0.1)))

            VStack(alignment: .leading, spacing: 3) {
                Text(info.due == 0 ? "Focus goal: no goal days yet" : "Focus goal: \(info.met) of \(info.due) goal days")
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                HStack(spacing: 4) {
                    if let up = change?.up {
                        Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
                    }
                    Text(change?.text ?? "\(FocusGoal.text(goal.minutes)) a day")
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(changeColor(change))
            }
            .frame(minWidth: 200, alignment: .leading)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                ForEach(0..<7, id: \.self) { i in
                    VStack(spacing: 3) {
                        Text(week.days[i].formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Day.isSameDay(week.days[i], Date()) ? Theme.accent : .secondary)
                        mark(info.days[i])
                    }
                    .help(dayHelp(i, info.days[i]))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityDays(info))

            Divider().frame(height: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "flame.fill")
                        .foregroundStyle(info.streakAtEnd >= 3 ? Color.orange : .secondary)
                    Text("\(week.isCurrent ? "Streak" : "Streak at the end"): \(info.streakAtEnd) \(info.streakAtEnd == 1 ? "day" : "days")")
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                }
                Text(WeeklyFocusGoal.streakDetail(info, isCurrent: week.isCurrent))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 170, alignment: .leading)
            .help(streakHelp(info))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    typealias Info = WeeklyFocusGoal.Info

    @ViewBuilder
    private func mark(_ state: WeeklyFocusGoal.DayState) -> some View {
        switch state {
        case .met:
            Image(systemName: "checkmark")
                .font(.system(size: 8, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 16, height: 16)
                .background(Circle().fill(Theme.good))
        case .missed:
            Circle().strokeBorder(Theme.warn, lineWidth: 1.5).frame(width: 16, height: 16)
        case .pending:
            ZStack {
                Circle().strokeBorder(Theme.track, lineWidth: 2)
                Circle().trim(from: 0, to: goal.todayProgress)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(1)
            }
            .frame(width: 16, height: 16)
        case .noGoal:
            Capsule().fill(Color.secondary.opacity(0.4)).frame(width: 8, height: 2).frame(width: 16, height: 16)
        case .future:
            Circle().strokeBorder(Theme.track, lineWidth: 1).frame(width: 16, height: 16)
        }
    }

    private func changeColor(_ change: (text: String, up: Bool?)?) -> Color {
        guard let up = change?.up else { return .secondary }
        return up ? Theme.good : Theme.warn
    }

    private func dayHelp(_ i: Int, _ state: WeeklyFocusGoal.DayState) -> String {
        let day = week.days[i]
        let name = day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        let done = FocusGoal.text(goal.done(on: day))
        let target = FocusGoal.text(goal.minutes)
        switch state {
        case .met: return "\(name): goal reached, \(done) of focus (goal \(target))"
        case .missed: return "\(name): goal missed, \(done) of \(target)"
        case .pending: return "\(name): \(done) of \(target) so far, \(FocusGoal.text(goal.leftToday)) to go"
        case .noGoal: return "\(name): not a goal day\(goal.done(on: day) > 0 && i < week.counted ? ", \(done) of focus" : "")"
        case .future: return "\(name): still to come"
        }
    }

    private func streakHelp(_ info: Info) -> String {
        var text = "Goal days in a row you reached the focus goal. \(info.streakAtStart) when the week began"
        text += week.isCurrent ? ", \(info.streakAtEnd) now." : ", \(info.streakAtEnd) at the end of the week."
        if info.bestInWeek > 0 { text += " Longest run inside the week: \(info.bestInWeek)." }
        text += " Days without a goal don't break it."
        return text
    }

    private func accessibilityDays(_ info: Info) -> String {
        let words = (0..<7).map { i -> String in
            let name = week.days[i].formatted(.dateTime.weekday(.wide))
            switch info.days[i] {
            case .met: return "\(name) reached"
            case .missed: return "\(name) missed"
            case .pending: return "\(name) still to do"
            case .noGoal: return "\(name) no goal"
            case .future: return "\(name) to come"
            }
        }
        return "Focus goal by day: " + words.joined(separator: ", ")
    }
}

/// The switch for the row, in the card's settings (only while the daily focus goal is on).
struct WeeklyFocusGoalSwitch: View {
    @AppStorage(WeeklyFocusGoal.key) private var isOn = true
    @ObservedObject private var goal = FocusGoal.shared

    var body: some View {
        if goal.isOn {
            Toggle("Show the focus goal and streak on this card", isOn: $isOn)
                .help("Goal days reached this week, a mark for each day and your focus streak, under the days. Also adds a line to Copy as text and Save to Journal.")
        }
    }
}

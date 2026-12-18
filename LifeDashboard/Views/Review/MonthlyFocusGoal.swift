import SwiftUI

/// Focus goal in the monthly review: a row on the Review screen's "Your month" card (under the
/// months side by side) with the daily focus goal for that month: goal days reached out of those
/// due, a little calendar with a mark for each day (and a tally for each week), how it compares
/// with the same days of the month before, and the streak (where it stood when the month began,
/// where it stands at the end or now, the longest run inside the month and the best ever).
/// It reads the same numbers as the Focus screen and the weekly review (FocusGoal: logged blocks
/// plus the one running now, today's goal and goal days) with the same streak rule: days without a
/// goal are skipped and an unfinished today doesn't break the run. The same line goes into "Copy
/// as text", Save to Journal and what Joey reads about the month (get_month).
/// Mac-only setting in UserDefaults (monthlyReview.focusGoal, on by default); nothing goes online.
@MainActor
enum MonthlyFocusGoal {
    static let key = "monthlyReview.focusGoal"

    /// Show the row on the "Your month" card.
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    typealias DayState = WeeklyFocusGoal.DayState

    struct Info {
        var met: Int
        var due: Int
        /// One for every day of the month, the 1st first.
        var days: [DayState]
        /// The streak as it stood the evening before the 1st.
        var streakAtStart: Int
        /// The streak at the end of the month (or now, for the month still going).
        var streakAtEnd: Int
        /// The longest run of goal days reached inside this month.
        var bestInMonth: Int

        var rate: Double? { due == 0 ? nil : Double(met) / Double(due) }
    }

    /// The goal for one month, or nil when the daily focus goal is off or has no goal days.
    /// `streaks: false` skips the streak look-back (for the month before, which only needs the count).
    static func info(_ month: MonthSummary, streaks: Bool = true) -> Info? {
        let goal = FocusGoal.shared
        guard goal.isOn, goal.minutes > 0, !goal.days.isEmpty else { return nil }
        let today = Day.start()
        var states: [DayState] = []
        var met = 0
        var due = 0
        var run = 0
        var best = 0
        for (i, day) in month.days.enumerated() {
            if i >= month.counted {
                states.append(.future)
                continue
            }
            guard goal.isGoalDay(day) else {
                states.append(.noGoal)
                continue
            }
            if goal.met(on: day) {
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
        var info = Info(met: met, due: due, days: states, streakAtStart: 0, streakAtEnd: 0, bestInMonth: best)
        if streaks {
            info.streakAtStart = WeeklyFocusGoal.streak(through: Day.adding(-1, to: month.start))
            info.streakAtEnd = month.counted == 0 ? 0 : WeeklyFocusGoal.streak(through: month.days[month.counted - 1])
        }
        return info
    }

    /// Empty places before the 1st in a Monday-first calendar (the card's weeks run Monday to Sunday).
    static func leadingBlanks(_ month: MonthSummary) -> Int {
        (Day.weekday(month.start) + 5) % 7
    }

    /// Goal days reached and due inside some days of the month.
    static func tally(_ info: Info, _ indices: [Int]) -> (met: Int, due: Int) {
        var met = 0
        var due = 0
        for i in indices where i < info.days.count {
            switch info.days[i] {
            case .met: met += 1; due += 1
            case .missed: due += 1
            default: break
            }
        }
        return (met, due)
    }

    /// "Up from 2 when the month began", in a few words.
    static func streakDetail(_ info: Info, isCurrent: Bool) -> String {
        let start = info.streakAtStart
        let end = info.streakAtEnd
        if end == 0 && start == 0 { return isCurrent ? "No streak going yet this month" : "No streak at the end of the month" }
        if end == 0 { return "A \(WeeklyFocusGoal.days(start)) streak ended this month" }
        if start == 0 { return "Started this month" }
        if end > start { return "Up from \(start) when the month began" }
        if end == start { return "Same as when the month began" }
        // The run broke and a new one began inside the month.
        return "The \(WeeklyFocusGoal.days(start)) streak ended; this one started this month"
    }

    /// "2 goal days more than the same days last month", or nil when there's nothing to compare.
    static func change(_ info: Info, before: Info?) -> (text: String, up: Bool?)? {
        guard let before, before.due > 0 || info.due > 0 else { return nil }
        let diff = info.met - before.met
        if diff == 0 { return ("Same as last month (\(before.met) of \(before.due))", nil) }
        return ("\(abs(diff)) \(abs(diff) == 1 ? "goal day" : "goal days") \(diff > 0 ? "more" : "fewer") than last month", diff > 0)
    }

    /// One line for "Copy as text" and the Journal.
    static func textLine(_ month: MonthSummary) -> String? {
        guard isOn, let info = info(month), info.due > 0 || info.streakAtEnd > 0 else { return nil }
        var line = "Focus goal (\(FocusGoal.text(FocusGoal.shared.minutes)) a day): reached on \(info.met) of \(info.due) goal days"
        line += month.isCurrent ? ", streak now \(info.streakAtEnd)" : ", streak \(info.streakAtEnd) at the end of the month"
        line += " (\(info.streakAtStart) when it began), longest run this month \(info.bestInMonth)"
        return line
    }

    /// The goal and streak for Joey (get_month), whatever the row's switch says.
    static func joeyLine(_ month: MonthSummary) -> String? {
        guard let info = info(month) else { return nil }
        let now = month.isCurrent ? "is now" : "was at the end of that month"
        var line = "Focus goal streak (goal days in a row the \(FocusGoal.text(FocusGoal.shared.minutes)) goal was reached): \(info.streakAtStart) when the month began, \(info.streakAtEnd) \(now); longest run inside the month \(info.bestInMonth)."
        let weeks = month.weeks.compactMap { range -> String? in
            let t = tally(info, Array(range))
            return t.due == 0 ? nil : "\(month.weekText(range)) \(t.met) of \(t.due)"
        }
        if !weeks.isEmpty { line += " Goal days reached by week: " + weeks.joined(separator: "; ") + "." }
        if let best = FocusStreak.shared.records().best { line += " Best streak ever: \(best.length)." }
        return line
    }
}

// MARK: - The row on the card

/// The focus goal for the month on the "Your month" card: goal days, a mark per day, the streak.
struct MonthlyFocusGoalRow: View {
    var month: MonthSummary
    var before: MonthSummary
    @AppStorage(MonthlyFocusGoal.key) private var isOn = true
    /// Ticks every 20 s, so a running focus block fills today's mark when the goal is reached.
    @ObservedObject private var goal = FocusGoal.shared

    typealias Info = MonthlyFocusGoal.Info

    var body: some View {
        if isOn, let info = MonthlyFocusGoal.info(month) {
            let earlier = before.hasAnything ? MonthlyFocusGoal.info(before, streaks: false) : nil
            content(info, change: MonthlyFocusGoal.change(info, before: earlier))
        }
    }

    private func content(_ info: Info, change: (text: String, up: Bool?)?) -> some View {
        let allMet = info.due > 0 && info.met == info.due
        return HStack(alignment: .top, spacing: 16) {
            Image(systemName: allMet ? "target" : "scope")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(allMet ? Theme.good : Theme.accent)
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
                if let rate = info.rate {
                    Text("\(Int((rate * 100).rounded()))% of goal days, \(FocusGoal.text(goal.minutes)) a day")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .frame(minWidth: 200, alignment: .leading)

            Spacer(minLength: 8)

            calendar(info)

            Divider().frame(height: 110)

            streak(info)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    // MARK: Calendar

    private func calendar(_ info: Info) -> some View {
        let blanks = MonthlyFocusGoal.leadingBlanks(month)
        let cells: [Int?] = Array(repeating: nil, count: blanks) + month.days.indices.map { Optional($0) }
        let rows: [[Int?]] = stride(from: 0, to: cells.count, by: 7).map { begin in
            let row = Array(cells[begin..<min(begin + 7, cells.count)])
            return row + Array(repeating: nil, count: 7 - row.count)
        }
        let symbols = Day.calendar.veryShortStandaloneWeekdaySymbols
        return Grid(horizontalSpacing: 5, verticalSpacing: 4) {
            GridRow {
                ForEach(0..<7, id: \.self) { column in
                    Text(symbols[(column + 1) % 7])
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text(" ").font(.caption2)
            }
            ForEach(rows.indices, id: \.self) { r in
                GridRow {
                    ForEach(0..<7, id: \.self) { column in
                        if let i = rows[r][column] {
                            mark(info.days[i])
                                .overlay(
                                    Circle()
                                        .strokeBorder(Theme.accent, lineWidth: 1)
                                        .padding(-3)
                                        .opacity(Day.isSameDay(month.days[i], Date()) ? 1 : 0)
                                )
                                .help(dayHelp(i, info.days[i]))
                        } else {
                            Color.clear.frame(width: 16, height: 16)
                        }
                    }
                    weekTally(info, rows[r].compactMap { $0 })
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDays(info))
    }

    /// "4/5" at the end of a calendar row: goal days reached that week.
    @ViewBuilder
    private func weekTally(_ info: Info, _ indices: [Int]) -> some View {
        let t = MonthlyFocusGoal.tally(info, indices)
        Text(t.due == 0 ? "–" : "\(t.met)/\(t.due)")
            .font(.caption2.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(t.due > 0 && t.met == t.due ? Theme.good : .secondary)
            .frame(minWidth: 26, alignment: .trailing)
            .help(t.due == 0 ? "No goal days counted this week yet" : "Goal reached on \(t.met) of \(t.due) goal days this week")
    }

    @ViewBuilder
    private func mark(_ state: MonthlyFocusGoal.DayState) -> some View {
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

    // MARK: Streak

    private func streak(_ info: Info) -> some View {
        let best = FocusStreak.shared.records().best
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "flame.fill")
                    .foregroundStyle(info.streakAtEnd >= 3 ? Color.orange : .secondary)
                Text("\(month.isCurrent ? "Streak" : "Streak at the end"): \(info.streakAtEnd) \(info.streakAtEnd == 1 ? "day" : "days")")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
            }
            Text(MonthlyFocusGoal.streakDetail(info, isCurrent: month.isCurrent))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Label("Longest run this month: \(info.bestInMonth)", systemImage: "arrow.right.to.line")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if let best, best.length > 0 {
                let thisMonth = best.length == info.bestInMonth && info.bestInMonth > 1
                let bestText: String = thisMonth ? "Best ever: \(best.length), this month" : "Best ever: \(best.length) (\(best.rangeText))"
                Label(bestText, systemImage: "trophy")
                    .font(.caption)
                    .foregroundStyle(thisMonth ? Theme.good : Color.secondary)
                    .lineLimit(1)
                    .monospacedDigit()
            }
        }
        .frame(minWidth: 190, alignment: .leading)
        .help(streakHelp(info))
    }

    // MARK: Words

    private func changeColor(_ change: (text: String, up: Bool?)?) -> Color {
        guard let up = change?.up else { return .secondary }
        return up ? Theme.good : Theme.warn
    }

    private func dayHelp(_ i: Int, _ state: MonthlyFocusGoal.DayState) -> String {
        let day = month.days[i]
        let name = day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        let done = FocusGoal.text(goal.done(on: day))
        let target = FocusGoal.text(goal.minutes)
        switch state {
        case .met: return "\(name): goal reached, \(done) of focus (goal \(target))"
        case .missed: return "\(name): goal missed, \(done) of \(target)"
        case .pending: return "\(name): \(done) of \(target) so far, \(FocusGoal.text(goal.leftToday)) to go"
        case .noGoal: return "\(name): not a goal day\(goal.done(on: day) > 0 ? ", \(done) of focus" : "")"
        case .future: return "\(name): still to come"
        }
    }

    private func streakHelp(_ info: Info) -> String {
        var text = "Goal days in a row you reached the focus goal. \(info.streakAtStart) when the month began"
        text += month.isCurrent ? ", \(info.streakAtEnd) now." : ", \(info.streakAtEnd) at the end of the month."
        if info.bestInMonth > 0 { text += " Longest run inside the month: \(info.bestInMonth)." }
        text += " Days without a goal don't break it."
        return text
    }

    private func accessibilityDays(_ info: Info) -> String {
        let reached = info.days.indices.filter { info.days[$0] == .met }
            .map { month.days[$0].formatted(.dateTime.day()) }
        let missed = info.days.indices.filter { info.days[$0] == .missed }
            .map { month.days[$0].formatted(.dateTime.day()) }
        var text = "Focus goal reached on \(info.met) of \(info.due) goal days."
        if !reached.isEmpty { text += " Reached on the " + reached.joined(separator: ", ") + "." }
        if !missed.isEmpty { text += " Missed on the " + missed.joined(separator: ", ") + "." }
        return text
    }
}

/// The switch for the row, on the "Your month" card (only while the daily focus goal is on).
struct MonthlyFocusGoalSwitch: View {
    @AppStorage(MonthlyFocusGoal.key) private var isOn = true
    @ObservedObject private var goal = FocusGoal.shared

    var body: some View {
        if goal.isOn {
            Toggle("Show the focus goal and streak on this card", isOn: $isOn)
                .font(.callout)
                .help("Goal days reached this month, a calendar mark for each day and your focus streak, under the months side by side. Also adds a line to Copy as text and Save to Journal.")
        }
    }
}

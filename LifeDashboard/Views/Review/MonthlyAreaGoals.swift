import SwiftUI

/// Area goals in the monthly review (22 Nov): the weekly targets set on the Focus screen's
/// "Area goals" panel (for example 5 h of Mind) checked week by week across a month, on the
/// Review screen's "Your month" card: "7 of 9 weekly goals reached", and for each area how
/// many weeks it was reached ("3 of 4 weeks"), a little mark per week (a tick when reached,
/// a part-filled ring when not, a live ring for the week still going) and how last month did.
/// A week belongs to the month its Sunday falls in ("weeks ending in November"), so every week
/// is counted whole and only once across months; the week running now counts once it has
/// started. Each week's minutes come from WeeklyAreaGoals.results, the same numbers as the
/// "Your week" card (the block running now counted under the area picked on the timer).
/// Only today's targets are kept, so earlier weeks are measured against the targets as they are
/// now. The same results go into "Copy as text", Save to Journal and Joey's get_month.
/// Mac-only settings in UserDefaults (monthlyReview.areaGoals for the row, monthlyAsk.areaGoals
/// for Joey, both on); nothing goes online.
@MainActor
enum MonthlyAreaGoals {
    static let key = "monthlyReview.areaGoals"
    static let joeyKey = "monthlyAsk.areaGoals"

    /// Show the row on the "Your month" card.
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    /// Let Joey read the month's area goals (get_month).
    static var joeyCanRead: Bool { UserDefaults.standard.object(forKey: joeyKey) as? Bool ?? true }

    /// One Monday-to-Sunday week that ends in the month, with each goal's result.
    struct Week: Identifiable {
        var start: Date
        var running: Bool
        var results: [WeeklyAreaGoals.Result]
        var id: Date { start }
        var label: String { WeeklyReview.rangeText(start) }
    }

    /// One area's goal across the month's weeks.
    struct Line: Identifiable {
        var area: LifeArea
        var target: Int
        /// This area's result in each week, oldest first (same order as Summary.weeks).
        var byWeek: [WeeklyAreaGoals.Result]
        var weekStarts: [Date]
        /// Weeks reached in the month before, and how many weeks it had (nil when not compared).
        var reachedBefore: Int?
        var weeksBefore: Int?
        var id: String { area.rawValue }

        /// The week still going, if it belongs to this month.
        var running: WeeklyAreaGoals.Result? { byWeek.first { $0.running } }
        /// Weeks reached, including the running week once it's reached.
        var reached: Int { byWeek.filter(\.reached).count }
        /// Weeks that count so far: finished ones, plus the running week once it's reached.
        var counted: Int { byWeek.filter { !$0.running || $0.reached }.count }
        var minutes: Int { byWeek.reduce(0) { $0 + $1.done } }
        var allReached: Bool { counted > 0 && reached == counted }
    }

    struct Summary {
        var weeks: [Week]
        var lines: [Line]
        var reached: Int { lines.reduce(0) { $0 + $1.reached } }
        var counted: Int { lines.reduce(0) { $0 + $1.counted } }
        var running: Bool { weeks.contains { $0.running } }
        var finishedWeeks: Int { weeks.filter { !$0.running }.count }
        var compared: Bool { lines.contains { $0.weeksBefore != nil } }
        var reachedBefore: Int { lines.reduce(0) { $0 + ($1.reachedBefore ?? 0) } }
        var countedBefore: Int { lines.reduce(0) { $0 + ($1.weeksBefore ?? 0) } }
    }

    /// Mondays of the weeks whose Sunday falls in the month starting `monthStart`, started weeks only.
    static func weekStarts(of monthStart: Date) -> [Date] {
        let today = Day.start()
        let length = MonthlyReview.length(of: monthStart)
        return (0..<length).compactMap { i -> Date? in
            let day = Day.adding(i, to: monthStart)
            guard Day.weekday(day) == 1 else { return nil }   // Sunday
            let start = WeeklyReview.weekStart(day)
            return start <= today ? start : nil
        }
    }

    /// A light week (only what WeeklyAreaGoals.results needs: its days, how many started, current or not).
    static func week(_ start: Date) -> WeekSummary {
        let days = (0..<7).map { Day.adding($0, to: start) }
        let today = Day.start()
        var w = WeekSummary(start: start, days: days, counted: days.filter { $0 <= today }.count)
        w.isCurrent = Day.isSameDay(start, WeeklyReview.weekStart())
        return w
    }

    /// The goals checked week by week for a month. nil when there are no goals or the panel is off.
    static func summary(_ month: MonthSummary, compare: Bool = true) -> Summary? {
        guard WeeklyAreaGoals.hasGoals else { return nil }
        let goals = FocusAreaGoals.shared
        let starts = weekStarts(of: month.start)
        let weeks = starts.map { start -> Week in
            let w = week(start)
            return Week(start: start, running: w.isCurrent, results: WeeklyAreaGoals.results(w, before: nil))
        }

        // The month before: weeks reached out of its finished weeks, per area.
        var beforeReached: [String: Int] = [:]
        var beforeWeeks = 0
        if compare {
            let previous = Calendar.current.date(byAdding: .month, value: -1, to: month.start) ?? Day.adding(-30, to: month.start)
            let earlier = weekStarts(of: previous).map { week($0) }.filter { !$0.isCurrent }
            beforeWeeks = earlier.count
            for w in earlier {
                for r in WeeklyAreaGoals.results(w, before: nil) where r.reached {
                    beforeReached[r.area.rawValue, default: 0] += 1
                }
            }
        }

        let lines = goals.areasWithGoals.compactMap { area -> Line? in
            guard let target = goals.target(for: area) else { return nil }
            var byWeek: [WeeklyAreaGoals.Result] = []
            var dates: [Date] = []
            for w in weeks {
                if let r = w.results.first(where: { $0.area == area }) {
                    byWeek.append(r)
                    dates.append(w.start)
                }
            }
            let compared = compare && beforeWeeks > 0
            return Line(area: area, target: target, byWeek: byWeek, weekStarts: dates,
                        reachedBefore: compared ? beforeReached[area.rawValue] ?? 0 : nil,
                        weeksBefore: compared ? beforeWeeks : nil)
        }
        return Summary(weeks: weeks, lines: lines)
    }

    /// "3 of 4 weeks", "1 of 1 week".
    static func weeksText(_ reached: Int, of counted: Int) -> String {
        "\(reached) of \(counted) \(counted == 1 ? "week" : "weeks")"
    }

    /// "7 of 9 weekly goals reached", "every weekly goal reached", "nothing finished yet".
    static func countText(_ s: Summary) -> String {
        guard s.counted > 0 else { return "first week still going" }
        if s.reached == s.counted { return s.counted == 1 ? "1 weekly goal reached" : "all \(s.counted) weekly goals reached" }
        return "\(s.reached) of \(s.counted) weekly goals reached"
    }

    /// "March", for "weeks ending in March".
    static func monthName(_ start: Date) -> String {
        start.formatted(.dateTime.month(.wide))
    }

    /// One line for "Copy as text" and the Journal, e.g. "Area goals: 7 of 9 weekly goals reached (Mind 3 of 4 weeks, Health 1 of 4 weeks)".
    static func textLine(_ month: MonthSummary) -> String? {
        guard isOn, let s = summary(month, compare: false), !s.lines.isEmpty else { return nil }
        let parts = s.lines.map { "\($0.area.title) \(weeksText($0.reached, of: $0.counted))" }
        let count = countText(s)
        let capitalised = String(count.prefix(1)).uppercased() + String(count.dropFirst())
        var line = "Area goals: \(capitalised) (" + parts.joined(separator: ", ") + ")"
        if s.running { line += ", this week still going" }
        return line
    }

    /// The month's area goals for Joey (MonthlyReview.report, get_month), whatever the row's switch says.
    static func joeyLine(_ month: MonthSummary) -> String? {
        guard joeyCanRead, let s = summary(month), !s.lines.isEmpty else { return nil }
        let weeks = s.weeks.map { $0.label + ($0.running ? " (still going)" : "") }.joined(separator: ", ")
        var result = "Weekly area goals (set on the Focus screen, \"Area goals\"), checked for each Monday-to-Sunday week ending in this month (\(weeks)): \(countText(s))."
        for line in s.lines {
            var text = " \(line.area.title) (\(FocusAreaGoals.text(line.target)) a week): reached \(weeksText(line.reached, of: line.counted))"
            let each = zip(line.weekStarts, line.byWeek).map { pair -> String in
                let (start, r) = pair
                return "\(WeeklyReview.rangeText(start)) \(FocusAreaGoals.text(r.done))" + (r.reached ? " ✓" : r.running ? " so far, \(r.status.lowercased())" : ", \(FocusAreaGoals.text(r.left)) short")
            }
            if !each.isEmpty { text += " (" + each.joined(separator: "; ") + ")" }
            if let before = line.reachedBefore, let weeksBefore = line.weeksBefore {
                text += "; last month \(weeksText(before, of: weeksBefore))"
            }
            result += text + "."
        }
        result += " Targets are the ones set now; earlier weeks are measured against them too. A week counts in the month its Sunday falls in. get_area_goals gives more detail on this week."
        return result
    }
}

// MARK: - The row on the card

/// The month's area goals on the "Your month" card: per area, how many weeks it was reached,
/// with a mark per week.
struct MonthlyAreaGoalsRow: View {
    var month: MonthSummary
    @AppStorage(MonthlyAreaGoals.key) private var isOn = true
    @ObservedObject private var goals = FocusAreaGoals.shared
    /// Ticks every 20 s, so a running focus block moves this week's rings.
    @ObservedObject private var goal = FocusGoal.shared
    @ObservedObject private var store = AppStore.shared

    var body: some View {
        let _ = goal.tick
        let _ = goals.targets
        if isOn, let summary = MonthlyAreaGoals.summary(month), !summary.lines.isEmpty {
            content(summary)
        }
    }

    private func content(_ s: MonthlyAreaGoals.Summary) -> some View {
        let allReached = s.counted > 0 && s.reached == s.counted
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: allReached ? "checkmark.seal.fill" : "target")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(allReached ? Theme.good : Theme.accent)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.secondary.opacity(0.1)))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Area goals: " + MonthlyAreaGoals.countText(s))
                        .font(.body.weight(.semibold))
                    Text(detail(s))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .monospacedDigit()
                }
                Spacer(minLength: 8)
                Button {
                    Router.shared.pane = .focus
                } label: {
                    Label("Change goals", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Area goals are set on the Focus screen, \"Area goals\"")
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 8, alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                ForEach(s.lines) { line in
                    chip(line)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    /// "Weeks ending in November: 3 finished, 1 still going · last month 5 of 8".
    private func detail(_ s: MonthlyAreaGoals.Summary) -> String {
        var text = "Weeks ending in \(MonthlyAreaGoals.monthName(month.start)): \(s.finishedWeeks) finished"
        if s.running { text += ", 1 still going" }
        if s.compared, s.countedBefore > 0 {
            text += " · last month \(s.reachedBefore) of \(s.countedBefore)"
        }
        return text
    }

    private func chip(_ line: MonthlyAreaGoals.Line) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: line.area.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(line.area.color)
                    .frame(width: 16)
                Text(line.area.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text("\(FocusAreaGoals.text(line.target)) a week")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(line.counted > 0 ? MonthlyAreaGoals.weeksText(line.reached, of: line.counted) : "Still going")
                    .font(.callout)
                    .foregroundStyle(line.allReached ? Theme.good : Color.primary)
                    .monospacedDigit()
            }
            HStack(spacing: 5) {
                ForEach(Array(zip(line.weekStarts, line.byWeek).enumerated()), id: \.offset) { pair in
                    mark(pair.element.1, start: pair.element.0)
                }
                Spacer(minLength: 4)
                Text(caption(line))
                    .font(.caption)
                    .foregroundStyle(captionColor(line))
                    .lineLimit(1)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(line.area.color.opacity(line.allReached ? 0.12 : 0.06)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility(line))
    }

    /// One week: a tick when reached, a ring filled as far as it got otherwise (live for the week still going).
    private func mark(_ r: WeeklyAreaGoals.Result, start: Date) -> some View {
        ZStack {
            if r.reached {
                Circle().fill(r.area.color)
                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
            } else {
                ProgressRing(progress: r.fraction, color: r.running ? r.area.color : Theme.warn, lineWidth: 2.5)
            }
        }
        .frame(width: 16, height: 16)
        .overlay {
            if r.running {
                Circle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1).padding(-3)
            }
        }
        .padding(3)
        .help(markHelp(r, start: start))
    }

    private func markHelp(_ r: WeeklyAreaGoals.Result, start: Date) -> String {
        let range = WeeklyReview.rangeText(start)
        let amount = "\(FocusAreaGoals.text(r.done)) of \(FocusAreaGoals.text(r.target))"
        if r.running { return "\(range) (this week): \(amount). \(r.status)" }
        return "\(range): \(amount). \(r.status)"
    }

    /// This week's status while it's going, otherwise how last month did.
    private func caption(_ line: MonthlyAreaGoals.Line) -> String {
        if let now = line.running, !now.reached { return "This week: " + now.status.prefix(1).lowercased() + String(now.status.dropFirst()) }
        if let before = line.reachedBefore, let weeks = line.weeksBefore {
            return "Last month \(before) of \(weeks)"
        }
        return ""
    }

    private func captionColor(_ line: MonthlyAreaGoals.Line) -> Color {
        if let now = line.running, !now.reached { return now.behind > 0 && now.showPace ? Theme.warn : Color.secondary }
        return Color.secondary
    }

    private func accessibility(_ line: MonthlyAreaGoals.Line) -> String {
        var text = "\(line.area.title), \(FocusAreaGoals.text(line.target)) a week: reached \(MonthlyAreaGoals.weeksText(line.reached, of: line.counted))"
        let c = caption(line)
        if !c.isEmpty { text += ". " + c }
        return text
    }
}

/// The switches for the row and for Joey, on the "Your month" card under the area switches.
struct MonthlyAreaGoalsSwitch: View {
    @AppStorage(MonthlyAreaGoals.key) private var isOn = true
    @AppStorage(MonthlyAreaGoals.joeyKey) private var joey = true

    var body: some View {
        HStack(spacing: 16) {
            Toggle("Show area goals week by week", isOn: $isOn)
                .help("How many weeks each of the Focus screen's area goals (like 5 h of Mind) was reached this month, with a mark per week. Also adds a line to Copy as text and Save to Journal.")
            Toggle("Joey can see the month's area goals", isOn: $joey)
                .help("When you ask Joey how your month went, he can say which area goals you kept up week by week.")
        }
        .font(.callout)
    }
}

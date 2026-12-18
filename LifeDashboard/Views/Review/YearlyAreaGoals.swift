import SwiftUI

/// Area goals in the yearly review (22 Nov): the weekly targets set on the Focus screen's
/// "Area goals" panel (for example 5 h of Mind) checked week by week across a whole year, on the
/// Review screen's "Your year" card: "31 of 46 weekly goals reached", and for each area how many
/// weeks it was reached ("38 of 46 weeks"), its longest run of weeks in a row, a little column per
/// month showing how many of that month's weeks were reached, and how the same weeks of last year did.
/// A week belongs to the month (and so the year) its Sunday falls in, exactly like the "Your month"
/// card (Views/MonthlyAreaGoals.swift), so the year adds up its months and every week is counted
/// whole and only once. Each week's minutes come from WeeklyAreaGoals.results, the same numbers as
/// the "Your week" card (the block running now counted under the area picked on the timer).
/// Only today's targets are kept, so earlier weeks are measured against the targets as they are now.
/// The same results go into "Copy as text", Save to Journal and Joey's get_year.
/// Mac-only settings in UserDefaults (yearlyReview.areaGoals for the row, yearlyAsk.areaGoals for
/// Joey, both on); nothing goes online.
@MainActor
enum YearlyAreaGoals {
    static let key = "yearlyReview.areaGoals"
    static let joeyKey = "yearlyAsk.areaGoals"

    /// Show the row on the "Your year" card.
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    /// Let Joey read the year's area goals (get_year).
    static var joeyCanRead: Bool { UserDefaults.standard.object(forKey: joeyKey) as? Bool ?? true }

    /// One area's weeks in one month of the year.
    struct Month {
        var start: Date
        var reached: Int
        /// Finished weeks, plus the running week once it's reached.
        var counted: Int
        var weeks: Int
        var minutes: Int
        var running: Bool
        var fraction: Double { counted > 0 ? Double(reached) / Double(counted) : 0 }
    }

    /// One area's goal across the year.
    struct Line: Identifiable {
        var area: LifeArea
        var target: Int
        /// Every week of the year so far, oldest first.
        var results: [WeeklyAreaGoals.Result]
        /// One entry per started month (same order as YearSummary.months).
        var byMonth: [Month]
        /// The longest run of reached weeks in a row, and the Monday it ended on.
        var bestRun: Int
        var bestRunEnd: Date?
        /// The run still going (reached weeks up to now, the running week counted once reached).
        var currentRun: Int
        /// Weeks reached in the same weeks of last year, and how many there were (nil when not compared).
        var reachedBefore: Int?
        var weeksBefore: Int?
        var id: String { area.rawValue }

        var running: WeeklyAreaGoals.Result? { results.first { $0.running } }
        var reached: Int { results.filter(\.reached).count }
        var counted: Int { results.filter { !$0.running || $0.reached }.count }
        var minutes: Int { results.reduce(0) { $0 + $1.done } }
        var allReached: Bool { counted > 0 && reached == counted }
        var rate: Int { counted > 0 ? Int((Double(reached) / Double(counted) * 100).rounded()) : 0 }
        /// The month with the most of its weeks reached (at least one).
        var bestMonth: Month? {
            byMonth.filter { $0.reached > 0 }.max { a, b in
                a.fraction != b.fraction ? a.fraction < b.fraction : a.reached < b.reached
            }
        }
    }

    struct Summary {
        var lines: [Line]
        var finishedWeeks: Int
        var running: Bool
        var reached: Int { lines.reduce(0) { $0 + $1.reached } }
        var counted: Int { lines.reduce(0) { $0 + $1.counted } }
        var compared: Bool { lines.contains { $0.weeksBefore != nil } }
        var reachedBefore: Int { lines.reduce(0) { $0 + ($1.reachedBefore ?? 0) } }
        var countedBefore: Int { lines.reduce(0) { $0 + ($1.weeksBefore ?? 0) } }
        /// The area with the longest run of weeks in a row.
        var bestRun: Line? { lines.filter { $0.bestRun >= 2 }.max { $0.bestRun < $1.bestRun } }
    }

    /// A year is up to 106 weeks of counting (with last year), so the answer is kept for a little while.
    private static var cache: [String: (at: Date, summary: Summary)] = [:]

    /// The goals checked week by week for a year. nil when there are no goals or the panel is off.
    static func summary(_ year: YearSummary, compare: Bool = true) -> Summary? {
        guard WeeklyAreaGoals.hasGoals else { return nil }
        let goals = FocusAreaGoals.shared
        let targets = goals.areasWithGoals.map { "\($0.rawValue)=\(goals.target(for: $0) ?? 0)" }.joined(separator: ",")
        let key = Day.key(year.start) + "|\(year.months.count)|\(compare)|\(goals.showPace)|" + targets
        let now = Date()
        if let hit = cache[key], now.timeIntervalSince(hit.at) < (year.isCurrent ? 20 : 600) {
            return hit.summary
        }

        // This year's weeks, month by month.
        var weekMonths: [(month: Int, week: WeekSummary)] = []
        for (i, month) in year.months.enumerated() {
            for start in MonthlyAreaGoals.weekStarts(of: month.start) {
                weekMonths.append((i, MonthlyAreaGoals.week(start)))
            }
        }
        let resultsByWeek = weekMonths.map { WeeklyAreaGoals.results($0.week, before: nil) }

        // The same weeks of last year: weeks whose Sunday fell in last year, up to a year ago today.
        var beforeReached: [String: Int] = [:]
        var beforeWeeks = 0
        if compare, let lastYear = Calendar.current.date(byAdding: .year, value: -1, to: year.start) {
            let cutoff = year.isCurrent ? (Calendar.current.date(byAdding: .year, value: -1, to: Day.start()) ?? Day.start()) : .distantFuture
            for i in 0..<12 {
                guard let monthStart = Calendar.current.date(byAdding: .month, value: i, to: lastYear) else { continue }
                for start in MonthlyAreaGoals.weekStarts(of: monthStart) where Day.adding(6, to: start) <= cutoff {
                    let w = MonthlyAreaGoals.week(start)
                    guard !w.isCurrent else { continue }
                    beforeWeeks += 1
                    for r in WeeklyAreaGoals.results(w, before: nil) where r.reached {
                        beforeReached[r.area.rawValue, default: 0] += 1
                    }
                }
            }
        }

        let lines = goals.areasWithGoals.compactMap { area -> Line? in
            guard let target = goals.target(for: area) else { return nil }
            var results: [WeeklyAreaGoals.Result] = []
            var starts: [Date] = []
            var months = year.months.map { Month(start: $0.start, reached: 0, counted: 0, weeks: 0, minutes: 0, running: false) }
            for (index, pair) in weekMonths.enumerated() {
                guard let r = resultsByWeek[index].first(where: { $0.area == area }) else { continue }
                results.append(r)
                starts.append(pair.week.start)
                months[pair.month].weeks += 1
                months[pair.month].minutes += r.done
                if r.reached { months[pair.month].reached += 1 }
                if !r.running || r.reached { months[pair.month].counted += 1 }
                if r.running { months[pair.month].running = true }
            }
            // Runs of reached weeks in a row (a running week that isn't reached yet doesn't break one).
            var run = 0, best = 0
            var bestEnd: Date? = nil
            for (r, start) in zip(results, starts) {
                if r.reached {
                    run += 1
                    if run > best { best = run; bestEnd = start }
                } else if !r.running {
                    run = 0
                }
            }
            let compared = compare && beforeWeeks > 0
            return Line(area: area, target: target, results: results, byMonth: months,
                        bestRun: best, bestRunEnd: bestEnd, currentRun: run,
                        reachedBefore: compared ? beforeReached[area.rawValue] ?? 0 : nil,
                        weeksBefore: compared ? beforeWeeks : nil)
        }
        let result = Summary(lines: lines,
                             finishedWeeks: weekMonths.filter { !$0.week.isCurrent }.count,
                             running: weekMonths.contains { $0.week.isCurrent })
        if cache.count > 12 { cache.removeAll() }
        cache[key] = (now, result)
        return result
    }

    /// "38 of 46 weeks".
    static func weeksText(_ reached: Int, of counted: Int) -> String {
        MonthlyAreaGoals.weeksText(reached, of: counted)
    }

    /// "31 of 46 weekly goals reached", "all 46 weekly goals reached".
    static func countText(_ s: Summary) -> String {
        guard s.counted > 0 else { return "first week still going" }
        if s.reached == s.counted { return s.counted == 1 ? "1 weekly goal reached" : "all \(s.counted) weekly goals reached" }
        return "\(s.reached) of \(s.counted) weekly goals reached"
    }

    /// "9 weeks in a row".
    static func runText(_ weeks: Int) -> String {
        "\(weeks) \(weeks == 1 ? "week" : "weeks") in a row"
    }

    /// One line for "Copy as text" and the Journal, e.g. "Area goals: 31 of 46 weekly goals reached (Mind 38 of 46 weeks, best run 9)".
    static func textLine(_ year: YearSummary) -> String? {
        guard isOn, let s = summary(year, compare: false), !s.lines.isEmpty, s.counted > 0 else { return nil }
        let parts = s.lines.map { line -> String in
            var text = "\(line.area.title) \(weeksText(line.reached, of: line.counted))"
            if line.bestRun >= 2 { text += ", best run \(line.bestRun)" }
            return text
        }
        let count = countText(s)
        let capitalised = String(count.prefix(1)).uppercased() + String(count.dropFirst())
        var line = "Area goals: \(capitalised) (" + parts.joined(separator: "; ") + ")"
        if s.running { line += ", this week still going" }
        return line
    }

    /// The year's area goals for Joey (YearlyAsk.report, get_year), whatever the row's switch says.
    static func joeyLine(_ year: YearSummary) -> String? {
        guard joeyCanRead, let s = summary(year), !s.lines.isEmpty else { return nil }
        var result = "Weekly area goals (set on the Focus screen, \"Area goals\"), checked for each Monday-to-Sunday week ending in this year (\(s.finishedWeeks) finished\(s.running ? ", 1 still going" : "")): \(countText(s))."
        for line in s.lines {
            var text = " \(line.area.title) (\(FocusAreaGoals.text(line.target)) a week): reached \(weeksText(line.reached, of: line.counted))"
            if line.counted > 0 { text += " (\(line.rate)%)" }
            text += ", \(FocusAreaGoals.text(line.minutes)) in all"
            if line.bestRun >= 2, let end = line.bestRunEnd {
                text += "; longest run \(runText(line.bestRun)), ending the week of \(WeeklyReview.rangeText(end))"
            }
            if line.currentRun >= 2, line.currentRun != line.bestRun || line.results.last?.reached == true {
                text += "; current run \(runText(line.currentRun))"
            }
            let months = line.byMonth.filter { $0.weeks > 0 }.map { m -> String in
                "\(MonthlyReview.shortName(m.start)) \(m.reached)/\(m.counted)" + (m.running ? " (a week still going)" : "")
            }
            if !months.isEmpty { text += "; month by month: " + months.joined(separator: ", ") }
            if let now = line.running { text += "; this week: \(now.status.lowercased())" }
            if let before = line.reachedBefore, let weeksBefore = line.weeksBefore {
                text += "; the same weeks of last year \(weeksText(before, of: weeksBefore))"
            }
            result += text + "."
        }
        result += " Targets are the ones set now; earlier weeks (and last year's) are measured against them too, so treat last year as a rough comparison. A week counts in the month its Sunday falls in. get_area_goals gives more detail on this week."
        return result
    }
}

// MARK: - The row on the card

/// The year's area goals on the "Your year" card: per area, how many weeks were reached,
/// the longest run, and a little column per month.
struct YearlyAreaGoalsRow: View {
    var year: YearSummary
    @AppStorage(YearlyAreaGoals.key) private var isOn = true
    @ObservedObject private var goals = FocusAreaGoals.shared
    /// Ticks every 20 s, so a running focus block moves this week.
    @ObservedObject private var goal = FocusGoal.shared
    @ObservedObject private var store = AppStore.shared

    var body: some View {
        let _ = goal.tick
        let _ = goals.targets
        if isOn, let summary = YearlyAreaGoals.summary(year), !summary.lines.isEmpty {
            content(summary)
        }
    }

    private func content(_ s: YearlyAreaGoals.Summary) -> some View {
        let allReached = s.counted > 0 && s.reached == s.counted
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: allReached ? "checkmark.seal.fill" : "target")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(allReached ? Theme.good : Theme.accent)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.secondary.opacity(0.1)))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Area goals: " + YearlyAreaGoals.countText(s))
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

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 8, alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                ForEach(s.lines) { line in
                    chip(line)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    /// "Weeks ending in 2026: 46 finished, 1 still going · best run 9 weeks (Mind) · last year 20 of 46".
    private func detail(_ s: YearlyAreaGoals.Summary) -> String {
        var text = "Weeks ending in \(YearlyReview.name(year.start)): \(s.finishedWeeks) finished"
        if s.running { text += ", 1 still going" }
        if let best = s.bestRun { text += " · best run \(best.bestRun) weeks (\(best.area.title))" }
        if s.compared, s.countedBefore > 0 {
            text += " · last year \(s.reachedBefore) of \(s.countedBefore)"
        }
        return text
    }

    private func chip(_ line: YearlyAreaGoals.Line) -> some View {
        VStack(alignment: .leading, spacing: 6) {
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
                Text(line.counted > 0 ? YearlyAreaGoals.weeksText(line.reached, of: line.counted) : "Still going")
                    .font(.callout)
                    .foregroundStyle(line.allReached ? Theme.good : Color.primary)
                    .monospacedDigit()
            }
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<12, id: \.self) { i in
                    column(line, index: i)
                }
                Spacer(minLength: 8)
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

    /// One month: a little column filled as far as that month's weeks were reached; faint for months still to come.
    private func column(_ line: YearlyAreaGoals.Line, index i: Int) -> some View {
        let month = line.byMonth.indices.contains(i) ? line.byMonth[i] : nil
        let height: CGFloat = 22
        let fill = month.map { $0.counted > 0 ? CGFloat($0.fraction) : 0 } ?? 0
        let colour: Color = (month?.reached ?? 0) == (month?.counted ?? -1) ? line.area.color : line.area.color.opacity(0.7)
        return VStack(spacing: 2) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(month == nil ? Theme.track.opacity(0.4) : Theme.track)
                RoundedRectangle(cornerRadius: 2)
                    .fill(colour)
                    .frame(height: height * fill)
            }
            .frame(width: 9, height: height)
            .overlay {
                if month?.running == true {
                    RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.35), lineWidth: 1).padding(-2)
                }
            }
            Text(monthLetter(i))
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
        }
        .help(columnHelp(line, month: month, index: i))
    }

    private func monthLetter(_ i: Int) -> String {
        let symbols = Calendar.current.veryShortMonthSymbols
        return symbols.indices.contains(i) ? symbols[i] : ""
    }

    private func columnHelp(_ line: YearlyAreaGoals.Line, month: YearlyAreaGoals.Month?, index i: Int) -> String {
        let names = Calendar.current.monthSymbols
        let name = names.indices.contains(i) ? names[i] : ""
        guard let month else { return "\(name): still to come" }
        guard month.weeks > 0 else { return "\(name): no week has ended yet" }
        var text = "\(name): \(line.area.title) reached \(YearlyAreaGoals.weeksText(month.reached, of: month.counted)), \(FocusAreaGoals.text(month.minutes)) in all"
        if month.running { text += " (this week still going)" }
        return text
    }

    /// This week's status while it's going, otherwise the best run and how last year did.
    private func caption(_ line: YearlyAreaGoals.Line) -> String {
        if let now = line.running, !now.reached { return "This week: " + now.status.prefix(1).lowercased() + String(now.status.dropFirst()) }
        var parts: [String] = []
        if line.bestRun >= 2 { parts.append("Best run \(line.bestRun)") }
        if let before = line.reachedBefore, let weeks = line.weeksBefore {
            parts.append("last year \(before) of \(weeks)")
        }
        let text = parts.joined(separator: " · ")
        return text.prefix(1).uppercased() + String(text.dropFirst())
    }

    private func captionColor(_ line: YearlyAreaGoals.Line) -> Color {
        if let now = line.running, !now.reached { return now.behind > 0 && now.showPace ? Theme.warn : Color.secondary }
        return Color.secondary
    }

    private func accessibility(_ line: YearlyAreaGoals.Line) -> String {
        var text = "\(line.area.title), \(FocusAreaGoals.text(line.target)) a week: reached \(YearlyAreaGoals.weeksText(line.reached, of: line.counted)) this year"
        if line.bestRun >= 2 { text += ", longest run \(YearlyAreaGoals.runText(line.bestRun))" }
        if let now = line.running, !now.reached { text += ". This week: \(now.status)" }
        return text
    }
}

/// The switches for the row and for Joey, in the "Your year" card's settings under the area switches.
struct YearlyAreaGoalsSwitch: View {
    @AppStorage(YearlyAreaGoals.key) private var isOn = true
    @AppStorage(YearlyAreaGoals.joeyKey) private var joey = true

    var body: some View {
        HStack(spacing: 16) {
            Toggle("Show area goals across the year", isOn: $isOn)
                .help("How many weeks each of the Focus screen's area goals (like 5 h of Mind) was reached this year, the longest run and a column per month. Also adds a line to Copy as text and Save to Journal.")
            Toggle("Joey can see the year's area goals", isOn: $joey)
                .help("When you ask Joey how your year went, he can say which area goals you kept up, month by month.")
        }
        .font(.callout)
    }
}

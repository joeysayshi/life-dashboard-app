import SwiftUI

/// Area goals in the weekly review and for Joey (22 Nov): the weekly targets set on the Focus
/// screen's "Area goals" panel (for example 5 h of Mind) checked against a week on the Review
/// screen's "Your week" card: a row under "Focus by area" with a small ring per area, "2 of 3
/// reached", and how each one did (reached, on pace, behind, or short for a finished week).
/// The same results go into "Copy as text", Save to Journal and Joey's get_week, and Joey gets
/// his own get_area_goals tool, so "how are my area goals going?" gets a real answer: this
/// week's progress, how much a day is left to reach each one, and how last week went.
/// Minutes come from WeeklyFocusAreas.split (the card's days, the block running now counted
/// under the area picked on the timer). Only today's targets are kept, so a past week is
/// measured against the targets as they are now. Mac-only settings in UserDefaults
/// (weeklyReview.areaGoals for the row, weeklyAsk.areaGoals for Joey, both on); nothing goes online.
@MainActor
enum WeeklyAreaGoals {
    static let key = "weeklyReview.areaGoals"
    static let joeyKey = "weeklyAsk.areaGoals"

    /// Show the row on the "Your week" card.
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    /// Let Joey read the area goals (get_week and get_area_goals).
    static var joeyCanRead: Bool { UserDefaults.standard.object(forKey: joeyKey) as? Bool ?? true }

    /// Goals exist and the Focus screen's panel is on.
    static var hasGoals: Bool {
        let goals = FocusAreaGoals.shared
        return goals.isOn && !goals.areasWithGoals.isEmpty
    }

    /// One area's goal for one week.
    struct Result: Identifiable {
        var area: LifeArea
        var target: Int
        var done: Int
        /// The same days of the week before, in this area.
        var before: Int
        /// Minutes an even pace would have reached by the end of the last counted day.
        var pace: Int
        /// The week is still going (this week, before Sunday is over).
        var running: Bool
        /// Say "on pace" or "behind" (the Area goals panel's own setting).
        var showPace: Bool
        var id: String { area.rawValue }
        var fraction: Double { target > 0 ? Double(done) / Double(target) : 0 }
        var reached: Bool { done >= target }
        var left: Int { max(0, target - done) }
        var behind: Int { max(0, pace - done) }

        /// "Reached", "Reached, 1 h over", "2 h to go, on pace", "1 h short".
        @MainActor var status: String {
            if reached {
                let over = done - target
                return over > 0 ? "Reached, \(FocusAreaGoals.text(over)) over" : "Reached"
            }
            guard running else { return "\(FocusAreaGoals.text(left)) short" }
            if showPace {
                return behind > 0 ? "\(FocusAreaGoals.text(left)) to go, \(FocusAreaGoals.text(behind)) behind"
                                  : "\(FocusAreaGoals.text(left)) to go, on pace"
            }
            return "\(FocusAreaGoals.text(left)) to go"
        }

        @MainActor var statusColor: Color {
            if reached { return Theme.good }
            if !running { return Theme.warn }
            return Color.secondary
        }
    }

    /// The goals checked against a week. Empty when there are no goals or the panel is off.
    static func results(_ week: WeekSummary, before: WeekSummary?) -> [Result] {
        guard hasGoals else { return [] }
        let goals = FocusAreaGoals.shared
        let split = WeeklyFocusAreas.split(week, before: before)
        var now: [String: Int] = [:]
        var then: [String: Int] = [:]
        for line in split.lines {
            if let area = line.area {
                now[area.rawValue] = line.minutes
                then[area.rawValue] = line.before
            }
        }
        let running = week.isCurrent
        let counted = max(1, week.counted)
        return goals.areasWithGoals.compactMap { area -> Result? in
            guard let target = goals.target(for: area) else { return nil }
            let pace = Int((Double(target) * Double(counted) / 7).rounded())
            return Result(area: area, target: target, done: now[area.rawValue] ?? 0,
                          before: then[area.rawValue] ?? 0, pace: pace, running: running,
                          showPace: goals.showPace)
        }
    }

    /// "2 of 3 reached", "All 3 reached", "Goal reached".
    static func countText(_ results: [Result]) -> String {
        let reached = results.filter(\.reached).count
        if reached == results.count {
            return results.count == 1 ? "goal reached" : "all \(results.count) reached"
        }
        return "\(reached) of \(results.count) reached"
    }

    /// One line for "Copy as text" and the Journal, e.g. "Area goals: 2 of 3 reached (Mind 5 h of 5 h, Health 1 h of 3 h)".
    static func textLine(_ week: WeekSummary) -> String? {
        guard isOn else { return nil }
        let results = Self.results(week, before: nil)
        guard !results.isEmpty else { return nil }
        let parts = results.map { "\($0.area.title) \(FocusAreaGoals.text($0.done)) of \(FocusAreaGoals.text($0.target))\($0.reached ? " ✓" : "")" }
        let count = countText(results)
        let capitalised = String(count.prefix(1)).uppercased() + String(count.dropFirst())
        let list = parts.joined(separator: ", ")
        return "Area goals: \(capitalised) (\(list))"
    }

    /// The area goals for Joey's get_week (Views/WeeklyAsk.swift), whatever the row's switch says.
    static func joeyLine(_ week: WeekSummary, before: WeekSummary) -> String? {
        guard joeyCanRead else { return nil }
        let results = Self.results(week, before: before)
        guard !results.isEmpty else { return nil }
        let parts = results.map { r -> String in
            "\(r.area.title) \(FocusAreaGoals.text(r.done)) of a \(FocusAreaGoals.text(r.target)) weekly goal (\(r.status.lowercased()))"
        }
        return "Weekly area goals (set on the Focus screen, \"Area goals\"): \(countText(results)); " + parts.joined(separator: "; ") + "."
    }

    // MARK: Joey's get_area_goals

    /// Everything Joey needs to answer "how are my area goals going?".
    static func report(weeksBack asked: Int?) -> String {
        guard joeyCanRead else {
            return "The user has switched off Joey reading their area goals (Review screen, \"Your week\" card settings, \"Joey can see area goals\"). Say so."
        }
        let goals = FocusAreaGoals.shared
        guard goals.isOn else {
            return "The Focus screen's \"Area goals\" panel is switched off, so there are no area goals to check. The user can switch it on there and set a weekly target per life area (for example 5 h of Mind)."
        }
        guard !goals.areasWithGoals.isEmpty else {
            return "No area goals are set yet. The user can add one on the Focus screen, \"Area goals\" panel, \"Add a goal\": a weekly focus target for a life area (Work, Health, Mind…), like 5 h of Mind. Offer to explain; you can't set them yourself."
        }
        let review = WeeklyReview.shared
        let back = min(52, max(0, asked ?? 0))
        let week = review.summary(weekOf: Day.adding(-7 * back, to: Date()))
        let before = review.previous(week)
        let results = Self.results(week, before: before)

        var lines: [String] = []
        let which = back == 0 ? "This week" : back == 1 ? "Last week" : "The week \(back) weeks ago"
        let state = week.isCurrent
            ? (week.counted >= 7 ? "today is the last day" : "\(week.counted) of 7 days so far, today is \(Date().formatted(.dateTime.weekday(.wide)))")
            : "finished"
        lines.append("\(which), Monday to Sunday \(WeeklyReview.rangeText(week.start)) (\(state)). Area goals: \(countText(results)).")

        // Days still to go, counting today (a block today still counts).
        let daysLeft = week.isCurrent ? max(1, 7 - week.counted + 1) : 0
        for r in results {
            var parts = ["\(FocusAreaGoals.text(r.done)) of \(FocusAreaGoals.text(r.target))", r.status.lowercased()]
            if r.running, !r.reached, daysLeft > 0 {
                let perDay = Int((Double(r.left) / Double(daysLeft)).rounded(.up))
                parts.append("about \(FocusAreaGoals.text(perDay)) a day for the \(daysLeft) \(daysLeft == 1 ? "day" : "days") left including today")
            }
            if before.counted > 0 {
                parts.append("\(FocusAreaBreakdown.change(r.done - r.before)) on the same days of the week before")
            }
            lines.append("- \(r.area.title): " + parts.joined(separator: ", ") + ".")
        }

        // How the week before ended, for comparison (the whole week, not just the same days).
        let lastWeek = review.summary(weekOf: Day.adding(-7 * (back + 1), to: Date()))
        let last = Self.results(lastWeek, before: nil)
        if !last.isEmpty {
            let parts = last.map { "\($0.area.title) \(FocusAreaGoals.text($0.done)) of \(FocusAreaGoals.text($0.target))\($0.reached ? " (reached)" : " (\(FocusAreaGoals.text($0.left)) short)")" }
            lines.append("The whole week before: \(countText(last)); " + parts.joined(separator: ", ") + ".")
        }

        // Areas without a goal that still got time, so Joey can mention them.
        let split = WeeklyFocusAreas.split(week, before: nil)
        let others = split.lines.filter { line in
            guard let area = line.area, line.minutes > 0 else { return false }
            return goals.target(for: area) == nil
        }
        if !others.isEmpty {
            lines.append("Other areas without a goal this week: " + others.map { "\($0.title) \(FocusAreaBreakdown.text($0.minutes))" }.joined(separator: ", ") + ".")
        }
        if split.untaggedMinutes > 0 {
            lines.append("\(FocusAreaBreakdown.text(split.untaggedMinutes)) of focus has no area and doesn't count towards any goal; the user can give those blocks an area on the Focus screen's \"Focus by area\" panel.")
        }
        // Weeks in a row each goal was reached (23 Nov), whatever the panel's own runs switch says.
        if back == 0, let runs = FocusAreaGoalRuns.joeyLine() {
            lines.append(runs)
        }
        lines.append("Targets are the ones set now; earlier weeks are measured against them too. Minutes come from focus blocks filed under each area (the block running now counts).")
        lines.append("Answer from these numbers only: which goals are reached or on track, which need time and how much a day, briefly. Don't invent numbers. You can start a block for an area with focus_timer if the user asks.")
        return lines.joined(separator: "\n")
    }
}

// MARK: - The row on the card

/// The weekly area goals on the "Your week" card: a small ring per area with its status.
struct WeeklyAreaGoalsRow: View {
    var week: WeekSummary
    var before: WeekSummary
    @AppStorage(WeeklyAreaGoals.key) private var isOn = true
    @ObservedObject private var goals = FocusAreaGoals.shared
    /// Ticks every 20 s, so a running focus block moves the rings.
    @ObservedObject private var goal = FocusGoal.shared
    @ObservedObject private var store = AppStore.shared

    var body: some View {
        let _ = goal.tick
        let _ = goals.targets
        let results = WeeklyAreaGoals.results(week, before: before)
        if isOn, !results.isEmpty {
            content(results)
        }
    }

    private func content(_ results: [WeeklyAreaGoals.Result]) -> some View {
        let allReached = results.allSatisfy(\.reached)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: allReached ? "checkmark.seal.fill" : "target")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(allReached ? Theme.good : Theme.accent)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.secondary.opacity(0.1)))

                VStack(alignment: .leading, spacing: 3) {
                    let count = WeeklyAreaGoals.countText(results)
                    Text("Area goals: " + count)
                        .font(.body.weight(.semibold))
                    Text(detail(results))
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

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8, alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                ForEach(results) { result in
                    chip(result)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    private func detail(_ results: [WeeklyAreaGoals.Result]) -> String {
        let target = results.reduce(0) { $0 + $1.target }
        let done = results.reduce(0) { $0 + min($1.done, $1.target) }
        let left = results.reduce(0) { $0 + $1.left }
        var parts = ["\(FocusAreaGoals.text(done)) of \(FocusAreaGoals.text(target)) towards them"]
        if left > 0 {
            let running = results.first?.running ?? false
            parts.append(running ? "\(FocusAreaGoals.text(left)) still to go" : "\(FocusAreaGoals.text(left)) short")
        }
        return parts.joined(separator: ", ")
    }

    private func chip(_ r: WeeklyAreaGoals.Result) -> some View {
        HStack(spacing: 8) {
            ZStack {
                ProgressRing(progress: r.fraction, color: r.area.color, lineWidth: 3.5)
                if r.reached {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(r.area.color)
                } else {
                    Image(systemName: r.area.symbol)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(r.area.color)
                }
            }
            .frame(width: 26, height: 26)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(r.area.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(FocusAreaGoals.text(r.done)) of \(FocusAreaGoals.text(r.target))")
                        .font(.caption)
                        .monospacedDigit()
                }
                Text(r.status)
                    .font(.caption)
                    .foregroundStyle(r.statusColor)
                    .lineLimit(1)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(r.area.color.opacity(r.reached ? 0.12 : 0.06)))
        .help(chipHelp(r))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(r.area.title): \(FocusAreaGoals.text(r.done)) of \(FocusAreaGoals.text(r.target)). \(r.status)")
    }

    private func chipHelp(_ r: WeeklyAreaGoals.Result) -> String {
        var text = "\(r.area.title): \(FocusAreaGoals.text(r.done)) of a \(FocusAreaGoals.text(r.target)) weekly goal"
        if r.before > 0 || r.done > 0 {
            let diff = r.done - r.before
            text += diff == 0 ? ", same as the same days of the week before"
                              : ", \(FocusAreaBreakdown.change(diff)) on the same days of the week before"
        }
        if !r.running { text += ". Measured against today's target." }
        return text
    }
}

/// The switches for the row and for Joey, in the card's settings.
struct WeeklyAreaGoalsSwitch: View {
    @AppStorage(WeeklyAreaGoals.key) private var isOn = true
    @AppStorage(WeeklyAreaGoals.joeyKey) private var joey = true

    var body: some View {
        HStack(spacing: 16) {
            Toggle("Show area goals on this card", isOn: $isOn)
                .help("Which of the Focus screen's area goals (like 5 h of Mind) this week reached, under Focus by area. Also adds a line to Copy as text and Save to Journal.")
            Toggle("Joey can see area goals", isOn: $joey)
                .help("Ask Joey \"how are my area goals going?\" and he answers from these numbers; he also mentions them when you ask how your week went.")
        }
    }
}

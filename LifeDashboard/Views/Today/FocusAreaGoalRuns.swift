import SwiftUI

/// Area goal runs (23 Nov): how many weeks in a row each area goal on the Focus screen's
/// "Area goals" panel has been reached, shown on each ring's card ("4 weeks in a row") with a
/// strip of the last eight weeks (a filled dot when reached, an empty one when missed, an
/// outlined one for the week still going). A week that's still going and not reached yet
/// doesn't break a run; it just hasn't added to it. Weeks run Monday to Sunday and their
/// minutes come from WeeklyAreaGoals.results, the same numbers as the "Your week" card (the
/// block running now included). Only today's targets are kept, so earlier weeks are measured
/// against the targets as they are now, like the reviews. Looks back up to a year. Joey's
/// get_area_goals mentions the runs too. Mac-only switch in UserDefaults (focusAreaGoals.runs,
/// on); nothing goes online.
@MainActor
enum FocusAreaGoalRuns {
    static let key = "focusAreaGoals.runs"

    /// Show the runs on the Area goals cards (on by default).
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// How far back to look, in weeks (this week plus a year before it).
    static let weeksBack = 52
    /// How many weeks the little strip on each card shows.
    static let stripWeeks = 8

    /// One area's run of reached weeks.
    struct Run {
        var area: LifeArea
        /// Weeks reached in a row up to now (this week counts once it's reached).
        var current: Int
        /// Longest run in the weeks looked at, and the Monday of the week it ended.
        var best: Int
        var bestEnd: Date?
        /// This week is reached already.
        var thisWeekReached: Bool
        /// The last few weeks, oldest first: true reached, false missed, nil the week still going (not reached yet).
        var strip: [Bool?]
        var stripStarts: [Date]
        /// The run goes back as far as we look, so it may be longer.
        var atLimit: Bool
    }

    private static var cache: (key: String, at: Date, runs: [String: Run])?

    /// Runs for every area with a goal, by LifeArea raw value. Empty when there are no goals or the panel is off.
    static func runs() -> [String: Run] {
        guard WeeklyAreaGoals.hasGoals else { return [:] }
        let goals = FocusAreaGoals.shared
        let thisWeek = WeeklyReview.weekStart()
        let targets = goals.areasWithGoals.map { "\($0.rawValue)=\(goals.target(for: $0) ?? 0)" }.joined(separator: ",")
        let key = Day.key(thisWeek) + "|" + targets
        let now = Date()
        if let hit = cache, hit.key == key, now.timeIntervalSince(hit.at) < 20 {
            return hit.runs
        }

        // Oldest week first, ending with this week.
        let starts = (0...weeksBack).reversed().map { Day.adding(-7 * $0, to: thisWeek) }
        let results = starts.map { WeeklyAreaGoals.results(MonthlyAreaGoals.week($0), before: nil) }

        var out: [String: Run] = [:]
        for area in goals.areasWithGoals {
            var byWeek: [WeeklyAreaGoals.Result] = []
            var weekStarts: [Date] = []
            for (start, list) in zip(starts, results) {
                if let r = list.first(where: { $0.area == area }) {
                    byWeek.append(r)
                    weekStarts.append(start)
                }
            }
            // Runs of reached weeks in a row; a running week that isn't reached yet doesn't break one.
            var run = 0, best = 0, runStartIndex = 0
            var bestEnd: Date? = nil
            for (i, r) in byWeek.enumerated() {
                if r.reached {
                    if run == 0 { runStartIndex = i }
                    run += 1
                    if run > best { best = run; bestEnd = weekStarts[i] }
                } else if !r.running {
                    run = 0
                }
            }
            let tail = Array(byWeek.suffix(stripWeeks))
            let strip: [Bool?] = tail.map { r -> Bool? in
                if r.reached { return true }
                return r.running ? nil : false
            }
            out[area.rawValue] = Run(area: area, current: run, best: best, bestEnd: bestEnd,
                                     thisWeekReached: byWeek.last?.reached ?? false,
                                     strip: strip, stripStarts: Array(weekStarts.suffix(stripWeeks)),
                                     atLimit: run > 0 && runStartIndex == 0)
        }
        cache = (key, now, out)
        return out
    }

    /// "1 week", "4 weeks", "52+ weeks".
    static func weeksText(_ n: Int, atLimit: Bool = false) -> String {
        "\(n)\(atLimit ? "+" : "") \(n == 1 && !atLimit ? "week" : "weeks")"
    }

    /// The short line on a card: "4 weeks in a row", "3-week run, reach it to make 4", "Best run 5 weeks".
    static func line(_ run: Run) -> String? {
        if run.current > 0 {
            if run.thisWeekReached {
                return run.current == 1 ? "Reached 1 week so far" : "\(weeksText(run.current, atLimit: run.atLimit)) in a row"
            }
            return "\(run.current)-week run, reach it to make \(run.current + 1)"
        }
        if run.best >= 2 { return "Best run \(weeksText(run.best))" }
        return nil
    }

    /// Hover text: the run, the best run and what the dots mean.
    static func help(_ run: Run) -> String {
        var parts: [String] = []
        if run.current > 0 {
            parts.append("\(run.area.title) goal reached \(weeksText(run.current, atLimit: run.atLimit)) in a row\(run.thisWeekReached ? ", this week included" : "; this week isn't reached yet but still counts if you get there by Sunday").")
        } else {
            parts.append("No run going for \(run.area.title) right now.")
        }
        if run.best >= 2, let end = run.bestEnd {
            parts.append("Longest run in the last year: \(weeksText(run.best)), ending the week of \(WeeklyReview.rangeText(end)).")
        }
        parts.append("Dots: the last \(run.strip.count) weeks, oldest first. Filled reached, empty missed, outlined this week. Earlier weeks use today's target.")
        return parts.joined(separator: " ")
    }

    /// For Joey's get_area_goals: one line with every area's run.
    static func joeyLine() -> String? {
        let all = runs()
        let goals = FocusAreaGoals.shared
        let parts = goals.areasWithGoals.compactMap { area -> String? in
            guard let run = all[area.rawValue] else { return nil }
            var text = "\(area.title): "
            if run.current > 0 {
                text += "reached \(weeksText(run.current, atLimit: run.atLimit)) in a row"
                text += run.thisWeekReached ? " including this week" : " (this week not reached yet, still counts if reached by Sunday)"
            } else {
                text += "no run going"
            }
            if run.best >= 2 { text += ", longest run in the last year \(weeksText(run.best))" }
            return text
        }
        guard !parts.isEmpty else { return nil }
        return "Runs of weeks in a row each goal was reached (looking back up to a year, against today's targets): " + parts.joined(separator: "; ") + "."
    }
}

// MARK: - On each card

/// The run line and the eight-week dot strip under an Area goals ring.
struct FocusAreaGoalRunView: View {
    var run: FocusAreaGoalRuns.Run

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 3) {
                ForEach(Array(run.strip.enumerated()), id: \.offset) { _, week in
                    dot(week)
                }
            }
            .accessibilityHidden(true)
            if let line = FocusAreaGoalRuns.line(run) {
                HStack(spacing: 3) {
                    if run.current >= 2 || (run.current == 1 && run.thisWeekReached) {
                        Image(systemName: "flame.fill")
                            .foregroundStyle(run.thisWeekReached ? Theme.ember : Color.secondary)
                    }
                    Text(line)
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .help(FocusAreaGoalRuns.help(run))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FocusAreaGoalRuns.help(run))
    }

    @ViewBuilder
    private func dot(_ week: Bool?) -> some View {
        switch week {
        case .some(true):
            Circle().fill(run.area.color).frame(width: 7, height: 7)
        case .some(false):
            Circle().fill(Theme.track).frame(width: 7, height: 7)
        case .none:
            Circle().strokeBorder(run.area.color, lineWidth: 1.5).frame(width: 7, height: 7)
        }
    }
}

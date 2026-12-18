import SwiftUI
import AppKit

// MARK: - Breathing breaks in the weekly review (12 Dec)

/// "Breathing breaks" on the Review screen: a tile on the "Your week" card, after the other tiles,
/// with how many guided breathing breaks were finished in the card's week (Monday to Sunday, the one
/// picked with the arrows), the minutes, on how many days, and a coloured line comparing it with the
/// same days of the week before. A small Breathe button in its corner starts your usual break.
/// It reads the per-day history the Breathe window writes when a break finishes
/// (BreatheHistory in Views/Today/TodayBreathe.swift, kept on this Mac only, the last 120 days),
/// so weeks before 12 Dec show nothing. The tile hides itself when neither week had a break.
///
/// The same numbers go into "Copy as text" and Save to Journal ("Breathing breaks: 5, 12 min"),
/// and Joey hears them when you ask how your week went (get_week).
/// Switch: Review screen, "Your week" card settings, "Show the week's breathing breaks"
/// (UserDefaults weeklyReview.breathe, on). Nothing is written and nothing goes online; Tap In untouched.
@MainActor
enum WeeklyBreathe {
    static let key = "weeklyReview.breathe"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    struct Totals {
        var breaks = 0
        var seconds = 0
        var days = 0
        var minutes: Int { Int((Double(seconds) / 60).rounded()) }
    }

    /// The breaks in the week's counted days (all seven for a past week; the days so far for this one;
    /// the same number of days for the week before).
    static func totals(_ week: WeekSummary) -> Totals {
        let history = BreatheHistory.shared
        var t = Totals()
        for (i, day) in week.days.enumerated() where i < week.counted {
            let n = history.count(on: day)
            t.breaks += n
            t.seconds += history.seconds[BreatheHistory.dayString(day)] ?? 0
            if n > 0 { t.days += 1 }
        }
        return t
    }

    /// "5 breaks" / "1 break"
    static func breaksText(_ n: Int) -> String { "\(n) \(n == 1 ? "break" : "breaks")" }

    /// A line for Copy as text and Save to Journal. Nil when switched off or there were none.
    static func textLine(_ week: WeekSummary) -> String? {
        guard isOn else { return nil }
        let t = totals(week)
        guard t.breaks > 0 else { return nil }
        return "Breathing breaks: \(t.breaks)" + (t.minutes > 0 ? ", \(t.minutes) min" : "")
    }

    /// A line for Joey's get_week.
    static func joeyLine(_ week: WeekSummary) -> String? {
        guard isOn else { return nil }
        let t = totals(week)
        guard t.breaks > 0 else { return nil }
        var text = "Guided breathing breaks that week: \(t.breaks)"
        if t.minutes > 0 { text += ", \(t.minutes) minutes in all" }
        text += ", on \(t.days) \(t.days == 1 ? "day" : "days")."
        return text
    }
}

// MARK: - The tile

/// The tile on the "Your week" card. Looks like the card's other tiles (WeekStatTile).
@MainActor
struct WeeklyBreatheTile: View {
    var week: WeekSummary
    var before: WeekSummary
    @AppStorage(WeeklyBreathe.key) private var isOn = true
    @ObservedObject private var history = BreatheHistory.shared
    /// Refreshes when the ⌘K row's own count for today changes too.
    @AppStorage("breathe.doneCount") private var doneCount = 0

    var body: some View {
        let _ = (history.counts.count, doneCount)
        let now = WeeklyBreathe.totals(week)
        let then = WeeklyBreathe.totals(before)
        if isOn, now.breaks > 0 || then.breaks > 0 {
            tile(now, then)
        }
    }

    private func tile(_ now: WeeklyBreathe.Totals, _ then: WeeklyBreathe.Totals) -> some View {
        let change = compare(now, then)
        return Surface(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Breathing breaks")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button {
                        BreatheMore.startUsual()
                    } label: {
                        Image(systemName: "wind")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.accent)
                    .help("Breathe now: " + BreatheMore.usualSubtitle)
                    .accessibilityLabel("Start a breathing break")
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(now.breaks)")
                        .font(.stat(26))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(detail(now))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    if let up = change.up {
                        Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
                    }
                    Text(change.text)
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(color(change.up))
            }
        }
        .help("Guided breathing breaks finished this week, from the Breathe window (⌘K \u{201C}breathe\u{201D}, the menu bar, Today or Joey). Counted on this Mac only.")
    }

    /// The coloured line: "2 breaks more than last week", or a first-week note when last week had none.
    private func compare(_ now: WeeklyBreathe.Totals, _ then: WeeklyBreathe.Totals) -> (text: String, up: Bool?) {
        if then.breaks == 0 {
            return (now.breaks > 0 ? "None the week before" : " ", nil)
        }
        let describe: (Double) -> String = { WeeklyBreathe.breaksText(Int($0)) }
        if let result = WeeklyReview.change(Double(now.breaks), Double(then.breaks), describe: describe, steady: 1) {
            return result
        }
        return (" ", nil)
    }

    private func detail(_ t: WeeklyBreathe.Totals) -> String {
        if t.breaks == 0 { return "None yet" }
        var parts: [String] = []
        if t.minutes > 0 { parts.append("\(t.minutes) min") }
        parts.append("\(t.days) \(t.days == 1 ? "day" : "days")")
        return parts.joined(separator: " · ")
    }

    private func color(_ up: Bool?) -> Color {
        guard let up else { return .secondary }
        return up ? Theme.good : Theme.warn
    }
}

// MARK: - The switch

/// The switch in the "Your week" card's settings, with the other row switches.
struct WeeklyBreatheSwitch: View {
    @AppStorage(WeeklyBreathe.key) private var isOn = true

    var body: some View {
        Toggle("Show the week's breathing breaks", isOn: $isOn)
            .help("A \u{201C}Breathing breaks\u{201D} tile with the week's guided breaks, minutes and days, compared with last week, and a button to breathe now. Also adds a line to Copy as text, Save to Journal and what Joey knows about the week. Hidden in weeks with no breaks.")
    }
}

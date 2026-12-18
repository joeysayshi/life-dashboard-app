import SwiftUI
import AppKit

// MARK: - Breathe on the Today screen (12 Dec)

/// A small "Breathe" panel among the Today screen extras, so a breathing break can be started from
/// the main window and it's easy to see how often you've taken one lately:
/// - a Breathe button that starts your usual break (the pattern and length from "More ways to breathe",
///   or the original one-minute box break with that switched off),
/// - small Box, Relax (4-7-8) and Calm buttons for a different pattern this time,
/// - today's breaks and minutes, and a row of seven small bars for the last seven days,
///   with "this week" totals underneath.
/// The history is kept on this Mac only (UserDefaults breathe.history.count and breathe.history.seconds,
/// one number per day, the last 120 days). It's written each time a guided break finishes
/// (Services/Launcher/BreatheMore.swift), so it fills in from today; nothing goes online.
/// Switch: Settings, General, "Today screen extras", "Breathe: start a break, with today's count
/// and the last seven days" (UserDefaults today.breathe, off at first). Tap In untouched.
/// 13 Dec: an optional "3 days in a row" beside today's count, and from 6 pm a gentle note when no
/// break is done yet and the run would end tonight (UserDefaults today.breathe.run, off at first).
enum TodayBreathe {
    static let key = "today.breathe"
    /// "3 days in a row" beside today's count, and a gentle note in the evening when the run
    /// would end tonight (13 Dec). UserDefaults today.breathe.run, off at first.
    static let runKey = "today.breathe.run"
    /// The note about the run ending only shows from this hour (6 pm).
    static let noteHour = 18
}

/// Breathing breaks per day, counted on this Mac.
@MainActor
final class BreatheHistory: ObservableObject {
    static let shared = BreatheHistory()

    private static let countKey = "breathe.history.count"
    private static let secondsKey = "breathe.history.seconds"
    /// How many days are kept.
    private static let keepDays = 120

    @Published private(set) var counts: [String: Int]
    @Published private(set) var seconds: [String: Int]

    private init() {
        let d = UserDefaults.standard
        counts = d.dictionary(forKey: Self.countKey) as? [String: Int] ?? [:]
        seconds = d.dictionary(forKey: Self.secondsKey) as? [String: Int] ?? [:]
    }

    static func dayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// Called when a guided break finishes.
    func record(seconds length: Double, on date: Date = Date()) {
        let day = Self.dayString(date)
        counts[day, default: 0] += 1
        seconds[day, default: 0] += max(0, Int(length.rounded()))
        trim(now: date)
        let d = UserDefaults.standard
        d.set(counts, forKey: Self.countKey)
        d.set(seconds, forKey: Self.secondsKey)
    }

    /// Breaks on a day. For today it never shows fewer than the ⌘K Breathe row's own count,
    /// so breaks taken before this history started still count.
    func count(on date: Date) -> Int {
        let day = Self.dayString(date)
        let kept = counts[day] ?? 0
        if Calendar.current.isDateInToday(date) { return max(kept, BreatheMore.doneToday) }
        return kept
    }

    /// Minutes of breathing on a day (rounded to the nearest minute).
    func minutes(on date: Date) -> Int {
        Int((Double(seconds[Self.dayString(date)] ?? 0) / 60).rounded())
    }

    /// Days in a row with at least one break, ending on `date` (0 if that day has none).
    /// Counts back at most 120 days, as far as the history goes.
    func run(endingOn date: Date) -> Int {
        var run = 0
        var day = Calendar.current.startOfDay(for: date)
        while run < Self.keepDays, count(on: day) > 0 {
            run += 1
            guard let back = Calendar.current.date(byAdding: .day, value: -1, to: day) else { break }
            day = back
        }
        return run
    }

    /// The run as it stands today: counting today if there's a break already, otherwise the run that
    /// ended yesterday, which is still alive until midnight. `doneToday` says which one it is.
    func currentRun(now: Date = Date()) -> (days: Int, doneToday: Bool) {
        let today = run(endingOn: now)
        if today > 0 { return (today, true) }
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now) else { return (0, false) }
        return (run(endingOn: yesterday), false)
    }

    /// The last seven days, oldest first, ending today.
    func lastSeven(now: Date = Date()) -> [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        return (0..<7).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
    }

    private func trim(now: Date) {
        guard let cutoff = Calendar.current.date(byAdding: .day, value: -Self.keepDays, to: now) else { return }
        let oldest = Self.dayString(cutoff)
        counts = counts.filter { $0.key >= oldest }
        seconds = seconds.filter { $0.key >= oldest }
    }
}

/// The panel on Today, under Clocks with the other extras.
@MainActor
struct TodayBreathePanel: View {
    @ObservedObject private var history = BreatheHistory.shared
    @AppStorage(BreatheMore.key) private var moreWays = true
    @AppStorage(BreatheMore.patternKey) private var pattern = BreathePattern.box.rawValue
    @AppStorage(BreatheMore.minutesKey) private var minutes = 1
    /// Refreshes the count when the ⌘K row's own count changes too.
    @AppStorage("breathe.doneCount") private var doneCount = 0
    /// Days in a row beside today's count (Settings, General, "Today screen extras").
    @AppStorage(TodayBreathe.runKey) private var showRun = false

    var body: some View {
        let _ = (history.counts.count, doneCount, pattern, minutes, moreWays, showRun)
        Panel("Breathe") {
            Button {
                BreatheMore.startUsual()
            } label: {
                Label("Breathe", systemImage: "wind")
                    .font(.callout.weight(.medium))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.accent)
            .help(BreatheMore.usualSubtitle)
            .accessibilityLabel("Start a breathing break")
        } content: {
            TimelineView(.periodic(from: .now, by: 600)) { context in
                content(now: context.date)
            }
        }
    }

    private func content(now: Date) -> some View {
        let days = history.lastSeven(now: now)
        let counts = days.map { history.count(on: $0) }
        let todayCount = counts.last ?? 0
        let todayMinutes = history.minutes(on: now)
        let weekCount = counts.reduce(0, +)
        let weekMinutes = days.reduce(0) { $0 + history.minutes(on: $1) }
        let tallest = max(2, counts.max() ?? 0)
        let streak = history.currentRun(now: now)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(todayCount)")
                    .font(.stat(26))
                    .monospacedDigit()
                Text(todayCount == 1 ? "break today" : "breaks today")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if todayMinutes > 0 {
                    Text("\(todayMinutes) min")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if showRun, streak.doneToday, streak.days >= 2 {
                    runChip(days: streak.days)
                }
            }
            // A gentle note in the evening when there's a run of two days or more and no break yet today.
            if showRun, !streak.doneToday, streak.days >= 2 {
                runNote(days: streak.days, now: now)
            }
            // Seven small bars, one per day, today on the right.
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    let n = counts[index]
                    let isToday = index == days.count - 1
                    VStack(spacing: 4) {
                        ZStack(alignment: .bottom) {
                            Capsule().fill(Theme.track).frame(height: 36)
                            if n > 0 {
                                Capsule()
                                    .fill(Theme.accent.opacity(isToday ? 1 : 0.6))
                                    .frame(height: max(6, 36 * Double(min(n, tallest)) / Double(tallest)))
                            }
                        }
                        .frame(width: 10)
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(isToday ? .semibold : .regular))
                            .foregroundStyle(isToday ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .help(dayHelp(day, count: n))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(dayHelp(day, count: n))
                }
            }
            Text(weekLine(count: weekCount, minutes: weekMinutes))
                .font(.caption)
                .foregroundStyle(.secondary)
            if moreWays {
                HStack(spacing: 6) {
                    ForEach(BreathePattern.allCases) { p in
                        Button {
                            BreatheGuidePanel.show(p, minutes: BreatheMore.usualMinutes)
                        } label: {
                            Label(shortName(p), systemImage: p.symbol)
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(p.rawValue == pattern ? Theme.accent.opacity(0.18) : Theme.track.opacity(0.6)))
                        }
                        .buttonStyle(.plain)
                        .help("\(p.name): \(p.detail) · \(BreatheMore.usualMinutes) min")
                        .accessibilityLabel("Breathe: \(p.name)")
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// "3 days in a row", in a small tinted capsule beside today's count.
    private func runChip(days: Int) -> some View {
        Label("\(days) days in a row", systemImage: "flame.fill")
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(Theme.ember)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Theme.ember.opacity(0.14)))
            .help("You've taken at least one breathing break on each of the last \(days) days, today included.")
            .accessibilityLabel("\(days) days in a row with a breathing break")
    }

    /// No break yet today but a run is going: before 6 pm a quiet grey line, from 6 pm a gentle
    /// "ends tonight" note with a Breathe button that starts your usual break.
    @ViewBuilder
    private func runNote(days: Int, now: Date) -> some View {
        let evening = Calendar.current.component(.hour, from: now) >= TodayBreathe.noteHour
        if evening {
            HStack(spacing: 8) {
                Image(systemName: "flame")
                    .foregroundStyle(Theme.ember)
                Text("Your \(days)-day run ends tonight. One minute keeps it going.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Breathe") { BreatheMore.startUsual() }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .help(BreatheMore.usualSubtitle)
                    .accessibilityLabel("Start a breathing break to keep your run going")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.ember.opacity(0.10)))
            .accessibilityElement(children: .combine)
        } else {
            Label("\(days) days in a row so far. Today keeps it going.", systemImage: "flame")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func shortName(_ p: BreathePattern) -> String {
        p == .relax ? "4-7-8" : p.name
    }

    private func dayHelp(_ day: Date, count: Int) -> String {
        let name = Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        let mins = history.minutes(on: day)
        if count == 0 { return "\(name): no breaks" }
        return "\(name): \(count) break\(count == 1 ? "" : "s")" + (mins > 0 ? ", \(mins) min" : "")
    }

    private func weekLine(count: Int, minutes: Int) -> String {
        if count == 0 { return "No breaks in the last seven days yet. A minute helps." }
        var text = "Last 7 days: \(count) break\(count == 1 ? "" : "s")"
        if minutes > 0 { text += ", \(minutes) min" }
        return text
    }
}

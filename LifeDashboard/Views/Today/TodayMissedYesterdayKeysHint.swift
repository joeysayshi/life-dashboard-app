import SwiftUI

// MARK: - A "Keys" hint under Today's Missed yesterday block

/// Keys hint on Today (daily feature, 11 Dec; the top idea on the list). The Shift-1, Shift-2 … keys for
/// "I did it" on Today's amber "Missed yesterday" block (Views/Today/TodayMissedYesterdayKeys.swift) are
/// easy to miss, because the only sign of them is the small key cap beside each button. With this on, the
/// block ends with one quiet line, "⇧1 ⇧2 tick these for yesterday", so you notice them.
///
/// It only shows on the first few days the block shows with the keys on (5 days, counted once a day, so
/// opening Today ten times in one morning counts as one). After that it steps back by itself. "Got it"
/// hides it for good straight away, and "Show it again" in Settings brings it back for another 5 days.
///
/// The numbers in the hint are the real ones on the rows (they can have a gap after you fix one), and it
/// says "ticks this" when only one habit is listed. It never ticks anything itself, nothing new is sent
/// anywhere, and Tap In is untouched.
///
/// Off at first. Mac-only settings in UserDefaults: today.habits.missedYesterday.keys.hint (the switch,
/// in Settings, General, "Habits", under "Keys for “I did it”"), plus .times and .lastDay (how many days
/// it has shown, and the last one). It needs the block and its keys switched on.
enum TodayMissedYesterdayKeysHint {
    static let onKey = "today.habits.missedYesterday.keys.hint"
    static let timesKey = "today.habits.missedYesterday.keys.hint.times"
    static let lastDayKey = "today.habits.missedYesterday.keys.hint.lastDay"

    /// How many days the hint shows before it steps back by itself.
    static let maxTimes = 5

    /// Today as plain text ("2026-12-11"), so the count goes up once a day.
    static func dayStamp(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
}

/// The quiet line at the bottom of Today's Missed yesterday block. Shows nothing when it's off,
/// when the keys are off, or once it has had its few days.
struct TodayMissedYesterdayKeysHintLine: View {
    /// The habits listed in the block, in the block's order.
    let habitIDs: [UUID]

    @ObservedObject private var keys = TodayMissedYesterdayKeys.shared
    @AppStorage(TodayMissedYesterdayKeysHint.onKey) private var isOn = false
    @AppStorage(TodayMissedYesterdayKeys.key) private var keysOn = false
    @AppStorage(TodayMissedYesterdayKeysHint.timesKey) private var times = 0
    @AppStorage(TodayMissedYesterdayKeysHint.lastDayKey) private var lastDay = ""

    var body: some View {
        let _ = keys.order
        let numbers = habitIDs.compactMap { keys.number(for: $0) }.sorted()
        let today = TodayMissedYesterdayKeysHint.dayStamp()
        let stillShowing = times < TodayMissedYesterdayKeysHint.maxTimes || lastDay == today
        if isOn, keysOn, !numbers.isEmpty, stillShowing {
            HStack(spacing: 5) {
                Image(systemName: "keyboard")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(Array(numbers.prefix(2)), id: \.self) { number in
                    WelcomeSeenMarkAllKeyCap(key: "\u{21E7}\(number)")
                }
                if numbers.count > 2 {
                    Text("\u{2026}")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(numbers.count == 1 ? "ticks this for yesterday" : "tick these for yesterday")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Button("Got it") {
                    withAnimation(.easeOut(duration: 0.2)) {
                        times = TodayMissedYesterdayKeysHint.maxTimes
                        lastDay = ""
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Hide this hint for good. \u{201C}Show it again\u{201D} in Settings, General, \u{201C}Habits\u{201D} brings it back.")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(numbers.count == 1
                                ? "Shift \(numbers[0]) ticks this habit for yesterday"
                                : "Shift with a habit's number ticks it for yesterday")
            .help("Shift with the number beside a habit does the same as its \u{201C}I did it\u{201D}, while the Today screen is in front and you're not typing in a box.")
            .transition(.opacity)
            .onAppear {
                // Count each day once.
                if lastDay != today {
                    lastDay = today
                    times += 1
                }
            }
        }
    }
}

// MARK: - Settings

/// The checkbox in Settings, General, "Habits", under "Keys for “I did it”".
struct TodayMissedYesterdayKeysHintSettings: View {
    @AppStorage(TodayMissedYesterdayKeysHint.onKey) private var isOn = false
    @AppStorage(TodayMissedYesterdayKeys.key) private var keysOn = false
    @AppStorage(TodayMissedYesterday.onKey) private var blockOn = false
    @AppStorage(TodayMissedYesterdayKeysHint.timesKey) private var times = 0
    @AppStorage(TodayMissedYesterdayKeysHint.lastDayKey) private var lastDay = ""

    var body: some View {
        HStack(spacing: 8) {
            Toggle("A short \u{201C}Keys\u{201D} hint under the block the first few days", isOn: $isOn)
                .help("The Missed yesterday block on Today ends with \u{201C}\u{21E7}1 \u{21E7}2 tick these for yesterday\u{201D} on the first \(TodayMissedYesterdayKeysHint.maxTimes) days it shows, then steps back by itself. \u{201C}Got it\u{201D} hides it sooner. Nothing is sent anywhere.")
            if isOn && times >= TodayMissedYesterdayKeysHint.maxTimes
                && lastDay != TodayMissedYesterdayKeysHint.dayStamp() {
                Button("Show it again") {
                    times = 0
                    lastDay = ""
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .help("Show the hint for another \(TodayMissedYesterdayKeysHint.maxTimes) days")
            }
        }
        .disabled(!(blockOn && keysOn))
        .padding(.leading, 40)
    }
}

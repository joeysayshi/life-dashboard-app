import SwiftUI

// MARK: - A "Keys" hint under the welcome's Missed yesterday block

/// Keys hint on the welcome (daily feature, 11 Dec; the top idea on the list). The Shift-1, Shift-2 …
/// keys for "I did it" on the welcome's amber "Missed yesterday" block
/// (TapIn/WelcomeMissedYesterdayKeys.swift) are easy to miss, because the only sign of them is the
/// small key cap beside each button. With this on, the block ends with one quiet line,
/// "⇧1 ⇧2 tick these for yesterday", so you notice them. It's the welcome's twin of Today's hint
/// (Views/Today/TodayMissedYesterdayKeysHint.swift), with its own switch and its own count.
///
/// It only shows on the first few days the block shows with the keys on (5 days, counted once a day,
/// so tapping in three times in one morning counts as one). After that it steps back by itself.
/// "Got it" hides it for good straight away, and "Show it again" beside the checkbox brings it back
/// for another 5 days.
///
/// The numbers in the hint are the real ones on the rows (they can have a gap after you fix one), and
/// it says "ticks this" when only one habit is listed. It never ticks anything itself, nothing new is
/// sent anywhere, and the welcome only shows after you've tapped in, so the lock, the password, the
/// face check, the tokens, the alerts and the phone check are untouched.
///
/// Off at first. Mac-only settings in UserDefaults: welcome.habits.missedYesterday.keys.hint (the
/// checkbox on the Tap In screen, "Customise the welcome screen", "Today's habits", under "Keys for
/// “I did it”"), plus .times and .lastDay (how many days it has shown, and the last one). It needs
/// the block and its keys switched on.
enum WelcomeMissedYesterdayKeysHint {
    static let onKey = "welcome.habits.missedYesterday.keys.hint"
    static let timesKey = "welcome.habits.missedYesterday.keys.hint.times"
    static let lastDayKey = "welcome.habits.missedYesterday.keys.hint.lastDay"

    /// How many days the hint shows before it steps back by itself (the same as Today's).
    static let maxTimes = TodayMissedYesterdayKeysHint.maxTimes
}

/// The quiet line at the bottom of the welcome's Missed yesterday block. Shows nothing when it's off,
/// when the keys are off, or once it has had its few days.
struct WelcomeMissedYesterdayKeysHintLine: View {
    /// The habits listed in the block, in the block's order.
    let habitIDs: [UUID]

    @ObservedObject private var keys = WelcomeMissedYesterdayKeys.shared
    @AppStorage(WelcomeMissedYesterdayKeysHint.onKey) private var isOn = false
    @AppStorage(WelcomeMissedYesterdayKeys.key) private var keysOn = false
    @AppStorage(WelcomeMissedYesterdayKeysHint.timesKey) private var times = 0
    @AppStorage(WelcomeMissedYesterdayKeysHint.lastDayKey) private var lastDay = ""

    var body: some View {
        let _ = keys.order
        let numbers = habitIDs.compactMap { keys.number(for: $0) }.sorted()
        let today = TodayMissedYesterdayKeysHint.dayStamp()
        let stillShowing = times < WelcomeMissedYesterdayKeysHint.maxTimes || lastDay == today
        if isOn, keysOn, !numbers.isEmpty, stillShowing {
            HStack(spacing: 6) {
                Image(systemName: "keyboard")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                ForEach(Array(numbers.prefix(2)), id: \.self) { number in
                    WelcomeSeenMarkAllKeyCap(key: "\u{21E7}\(number)")
                }
                if numbers.count > 2 {
                    Text("\u{2026}")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text(numbers.count == 1 ? "ticks this for yesterday" : "tick these for yesterday")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Button("Got it") {
                    withAnimation(.easeOut(duration: 0.2)) {
                        times = WelcomeMissedYesterdayKeysHint.maxTimes
                        lastDay = ""
                    }
                    WelcomeWindow.shared.stayOpen()
                }
                .buttonStyle(.borderless)
                .font(.callout)
                .foregroundStyle(.secondary)
                .help("Hide this hint for good. \u{201C}Show it again\u{201D} on the Tap In screen, \u{201C}Customise the welcome screen\u{201D}, brings it back.")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(numbers.count == 1
                                ? "Shift \(numbers[0]) ticks this habit for yesterday"
                                : "Shift with a habit's number ticks it for yesterday")
            .help("Shift with the number beside a habit does the same as its \u{201C}I did it\u{201D}, while you're not typing in a box. Plain numbers still open launchpad apps.")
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

/// The checkbox under "Keys for “I did it”" in "Customise the welcome screen".
struct WelcomeMissedYesterdayKeysHintSettings: View {
    @AppStorage(WelcomeMissedYesterdayKeysHint.onKey) private var isOn = false
    @AppStorage(WelcomeMissedYesterdayKeys.key) private var keysOn = false
    @AppStorage(WelcomeMissedYesterday.key) private var blockOn = false
    @AppStorage(WelcomeMissedYesterdayKeysHint.timesKey) private var times = 0
    @AppStorage(WelcomeMissedYesterdayKeysHint.lastDayKey) private var lastDay = ""

    var body: some View {
        HStack(spacing: 8) {
            Toggle("A short \u{201C}Keys\u{201D} hint under the block the first few days", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("The welcome's Missed yesterday block ends with \u{201C}\u{21E7}1 \u{21E7}2 tick these for yesterday\u{201D} on the first \(WelcomeMissedYesterdayKeysHint.maxTimes) days it shows, then steps back by itself. \u{201C}Got it\u{201D} hides it sooner. Nothing is sent anywhere.")
            if isOn && times >= WelcomeMissedYesterdayKeysHint.maxTimes
                && lastDay != TodayMissedYesterdayKeysHint.dayStamp() {
                Button("Show it again") {
                    times = 0
                    lastDay = ""
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .help("Show the hint for another \(WelcomeMissedYesterdayKeysHint.maxTimes) days")
            }
        }
        .disabled(!(blockOn && keysOn))
        .padding(.leading, 48)
    }
}

import SwiftUI

// Missed yesterday on the welcome screen (11 Dec 2026).
// Under "Today's habits" on the welcome screen, a small amber block lists the habits you
// didn't tick yesterday (only ones scheduled then, and that existed then), each with a
// one-click "I did it" to fix the record and an x to leave it as missed.
// It's the same check as the Habits screen's note and the Today screen's block
// (Views/HabitMissedYesterday.swift, Views/Today/TodayMissedYesterday.swift), and it shares
// their "leave it as missed" list, so closing one anywhere closes it everywhere.
// Switch: Tap In screen, "Customise the welcome screen", under "Today's habits"
// (UserDefaults welcome.habits.missedYesterday, off at first). It has its own switch, so the
// Habits screen's and Today's switches don't turn this on or off.
// "I did it" uses the same store.toggleHabit as the week circles, so it syncs like any tick;
// nothing new is stored or sent anywhere. The lock, password and other Tap In checks are untouched.

enum WelcomeMissedYesterday {
    static let key = "welcome.habits.missedYesterday"
}

/// The amber "Missed yesterday" block under the welcome screen's habit chips.
/// Shows nothing when the switch is off or nothing was missed.
struct WelcomeMissedYesterdayRow: View {
    @EnvironmentObject var store: AppStore
    @AppStorage(WelcomeMissedYesterday.key) private var isOn = false
    @AppStorage(HabitMissedYesterday.dismissedKey) private var dismissed = ""
    /// The welcome screen's "today", fixed when it opened, so yesterday never shifts at midnight.
    let today: Date

    var body: some View {
        if isOn {
            let missed = TodayMissedYesterday.missed(store, dismissed: dismissed, today: today)
            if let first = missed.first {
                let dayName = first.day.formatted(.dateTime.weekday(.wide))
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(Theme.ember)
                        Text("Missed yesterday (\(dayName))")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 6)
                        Text("Did it but forgot to tick? Fix the record")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 6) {
                        ForEach(missed) { item in
                            row(item, dayName: dayName)
                        }
                    }
                    // "⇧1 ⇧2 tick these for yesterday" the first few days (TapIn/WelcomeMissedYesterdayKeysHint.swift).
                    WelcomeMissedYesterdayKeysHintLine(habitIDs: missed.map(\.habit.id))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .fill(Theme.ember.opacity(0.10))
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeOut(duration: 0.2), value: missed.count)
                .transition(.opacity)
                // Shift-1, Shift-2 … for "I did it" (TapIn/WelcomeMissedYesterdayKeys.swift).
                .onAppear { WelcomeMissedYesterdayKeys.shared.offer(missed, today: today) }
                .onChange(of: missed.map(\.id)) { _, _ in WelcomeMissedYesterdayKeys.shared.offer(missed, today: today) }
            }
        }
    }

    private func row(_ item: TodayMissedYesterday.Item, dayName: String) -> some View {
        let habit = item.habit
        let fixed = HabitMissedYesterday.streakIfFixed(habit, day: item.day, today: today)
        return HStack(spacing: 10) {
            Image(systemName: habit.symbol)
                .foregroundStyle(habit.area.color)
                .frame(width: 20)
            Text(habit.name)
                .font(.body.weight(.medium))
                .lineLimit(1)
            if fixed > 1 {
                Text("streak becomes \(fixed) days")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            // "⇧1" when the keys are on (TapIn/WelcomeMissedYesterdayKeys.swift).
            WelcomeMissedYesterdayKeyCap(habitID: habit.id)
            Button {
                withAnimation(.easeOut(duration: 0.25)) {
                    store.toggleHabit(habit.id, on: item.day)
                }
            } label: {
                Label("I did it", systemImage: "checkmark")
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.ember)
            .controlSize(.small)
            .help("Tick \(habit.name) for \(dayName)")
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    dismissed = HabitMissedYesterday.dismissing(habit.id, day: item.day, in: dismissed)
                }
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Leave \(habit.name) as missed and hide it here, on Today and on the Habits screen")
            .accessibilityLabel("Leave \(habit.name) as missed")
        }
    }
}

/// The checkbox under "Today's habits" in "Customise the welcome screen".
struct WelcomeMissedYesterdaySettings: View {
    @AppStorage(WelcomeMissedYesterday.key) private var isOn = false

    var body: some View {
        Toggle(isOn: $isOn) {
            Label("Show habits missed yesterday, each with \u{201C}I did it\u{201D}", systemImage: "exclamationmark.circle")
        }
        .help("An amber list under the habits of the ones you didn't tick yesterday, with \u{201C}I did it\u{201D} to fix the record and \u{00D7} to leave it as missed. Closing one also hides it on Today and the Habits screen. Nothing is sent anywhere.")
        // Shift-1, Shift-2 … for "I did it" (TapIn/WelcomeMissedYesterdayKeys.swift).
        WelcomeMissedYesterdayKeysSettings()
        // A short "Keys" hint under the block (TapIn/WelcomeMissedYesterdayKeysHint.swift).
        WelcomeMissedYesterdayKeysHintSettings()
    }
}

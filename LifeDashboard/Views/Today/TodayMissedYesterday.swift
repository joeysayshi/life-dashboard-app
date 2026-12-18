import SwiftUI

// Missed yesterday on Today (11 Dec 2026).
// The Habits panel on the Today screen gets a small amber block at the bottom listing
// the habits you didn't tick yesterday (only ones scheduled then, and that existed then),
// each with a one-click "I did it" to fix the record and an x to leave it as missed.
// It's the same check as the note on the Habits screen (Views/HabitMissedYesterday.swift),
// and it shares that note's "leave it as missed" list, so closing one here closes it there
// too, and the other way round.
// Switch: Settings, General, "Habits": "Habits missed yesterday on Today"
// (UserDefaults today.habits.missedYesterday, off at first). It has its own switch, so the
// Habits screen's "Missed yesterday" toggle doesn't turn this on or off.
// "I did it" uses the same store.toggleHabit as the week circles, so it syncs like any tick;
// nothing new is stored or sent anywhere. Tap In is untouched.

enum TodayMissedYesterday {
    static let onKey = "today.habits.missedYesterday"

    /// One habit missed yesterday.
    struct Item: Identifiable {
        let habit: Habit
        let day: Date
        var id: UUID { habit.id }
    }

    /// Active habits missed yesterday whose note hasn't been closed, in the usual habit order.
    @MainActor
    static func missed(_ store: AppStore, dismissed: String, today: Date = Date()) -> [Item] {
        store.activeHabits.compactMap { habit in
            guard let day = HabitMissedYesterday.missedDay(habit, today: today),
                  !HabitMissedYesterday.isDismissed(habit.id, day: day, in: dismissed) else { return nil }
            return Item(habit: habit, day: day)
        }
    }
}

/// The amber "Missed yesterday" block at the bottom of Today's Habits panel.
/// Shows nothing when the switch is off or nothing was missed.
struct TodayMissedYesterdayLine: View {
    @EnvironmentObject var store: AppStore
    @AppStorage(TodayMissedYesterday.onKey) private var isOn = false
    @AppStorage(HabitMissedYesterday.dismissedKey) private var dismissed = ""
    // Shift-1, Shift-2 … for "I did it" (Views/Today/TodayMissedYesterdayKeys.swift, off at first).
    @AppStorage(TodayMissedYesterdayKeys.key) private var keysOn = false

    var body: some View {
        if isOn {
            let missed = TodayMissedYesterday.missed(store, dismissed: dismissed)
            if let first = missed.first {
                let dayName = first.day.formatted(.dateTime.weekday(.wide))
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(Theme.ember)
                        Text("Missed yesterday (\(dayName))")
                            .font(.callout.weight(.medium))
                        Spacer(minLength: 6)
                        Text("Did it? Fix the record")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(missed) { item in
                        row(item, dayName: dayName)
                    }
                    // "⇧1 ⇧2 tick these for yesterday" the first few days the keys are on
                    // (Views/Today/TodayMissedYesterdayKeysHint.swift, off at first).
                    TodayMissedYesterdayKeysHintLine(habitIDs: missed.map(\.habit.id))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.ember.opacity(0.10))
                )
                .transition(.opacity)
                .background {
                    // Listens for Shift and a number while this block shows (only with the keys on).
                    if keysOn { TodayMissedYesterdayKeysCatcher().frame(width: 0, height: 0) }
                }
                .onAppear { TodayMissedYesterdayKeys.shared.offer(missed) }
                .onDisappear { TodayMissedYesterdayKeys.shared.forget() }
                .onChange(of: missed.map(\.habit.id)) { _, _ in
                    TodayMissedYesterdayKeys.shared.offer(TodayMissedYesterday.missed(store, dismissed: dismissed))
                }
            }
        }
    }

    private func row(_ item: TodayMissedYesterday.Item, dayName: String) -> some View {
        let habit = item.habit
        let fixed = HabitMissedYesterday.streakIfFixed(habit, day: item.day)
        return HStack(spacing: 9) {
            Image(systemName: habit.symbol)
                .foregroundStyle(habit.area.color)
                .frame(width: 20)
            Text(habit.name)
                .lineLimit(1)
            Spacer(minLength: 6)
            // "⇧1" when the keys are on (Views/Today/TodayMissedYesterdayKeys.swift).
            TodayMissedYesterdayKeyCap(habitID: habit.id)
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
            .help(fixed > 1
                  ? "Tick \(habit.name) for \(dayName). Your streak becomes \(fixed) days."
                  : "Tick \(habit.name) for \(dayName)")
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    dismissed = HabitMissedYesterday.dismissing(habit.id, day: item.day, in: dismissed)
                }
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Leave \(habit.name) as missed and hide it here and on the Habits screen")
            .accessibilityLabel("Leave \(habit.name) as missed")
        }
    }
}

/// The checkbox in Settings, General, "Habits".
struct TodayMissedYesterdaySettings: View {
    @AppStorage(TodayMissedYesterday.onKey) private var isOn = false

    var body: some View {
        Toggle("Habits missed yesterday on Today, each with \u{201C}I did it\u{201D}", isOn: $isOn)
            .help("The Habits panel on the Today screen lists the habits you didn't tick yesterday, with \u{201C}I did it\u{201D} to fix the record and \u{00D7} to leave it as missed. Closing one also hides it on the Habits screen. Nothing is sent anywhere.")
    }
}

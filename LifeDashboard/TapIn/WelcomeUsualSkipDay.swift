import SwiftUI

// Usual skip day on the welcome screen (11 Dec 2026).
// Under the habit chips on the welcome screen, a small line for any habit still to do today
// when today is the weekday you skip most for it: "Fridays are your usual skip day for Gym
// (4 of 12 missed)", with "Tick it" and an x. It's the same check as the hint on the Today
// screen (Views/Today/TodayUsualSkipDay.swift), which uses the 12-week count behind the
// "Most missed" line in each habit's month calendar (Views/HabitMostMissed.swift), and it
// shares Today's "hide until tomorrow" list, so closing it here closes it on Today too.
// Switch: Tap In screen, "Customise the welcome screen", under "Today's habits"
// (UserDefaults welcome.habits.usualSkipDay, off at first). It has its own switch, so the
// Today screen's switch doesn't turn this on or off.
// "Tick it" uses the same store.toggleHabit as the chips, so it syncs like any tick;
// nothing new is stored or sent anywhere. The lock, password and other Tap In checks are untouched.

enum WelcomeUsualSkipDay {
    static let key = "welcome.habits.usualSkipDay"

    /// True when the switch is on and at least one habit has today as its usual skip day.
    @MainActor
    static func shows(_ store: AppStore, today: Date) -> Bool {
        guard UserDefaults.standard.bool(forKey: key) else { return false }
        let hidden = UserDefaults.standard.string(forKey: TodayUsualSkipDay.hiddenKey) ?? ""
        return !TodayUsualSkipDay.items(store, hidden: hidden, today: today).isEmpty
    }
}

/// The hint lines under the welcome screen's habit chips. Shows nothing when switched off,
/// when the habit is ticked or closed, or when today isn't anyone's usual skip day.
struct WelcomeUsualSkipDayRow: View {
    @EnvironmentObject var store: AppStore
    @AppStorage(WelcomeUsualSkipDay.key) private var isOn = false
    @AppStorage(TodayUsualSkipDay.hiddenKey) private var hidden = ""
    /// The welcome screen's "today", fixed when it opened, so the hint never shifts at midnight.
    let today: Date

    var body: some View {
        if isOn {
            let items = TodayUsualSkipDay.items(store, hidden: hidden, today: today)
            if !items.isEmpty {
                let days = HabitMostMissed.plural(Day.weekday(today))
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(items) { item in
                        row(item, days: days)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .fill(Theme.ember.opacity(0.08))
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeOut(duration: 0.2), value: items.count)
                .transition(.opacity)
            }
        }
    }

    private func row(_ item: TodayUsualSkipDay.Item, days: String) -> some View {
        let habit = item.habit
        return HStack(spacing: 10) {
            Image(systemName: "calendar.badge.exclamationmark")
                .foregroundStyle(Theme.ember)
                .frame(width: 20)
            Text("\(days) are your usual skip day for \(habit.name)")
                .font(.body)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(item.missed) of \(item.scheduled) missed")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            Spacer(minLength: 6)
            Button {
                withAnimation(.spring(duration: 0.3)) {
                    store.toggleHabit(habit.id, on: today)
                }
            } label: {
                Label("Tick it", systemImage: "checkmark")
            }
            .buttonStyle(.bordered)
            .tint(Theme.ember)
            .controlSize(.small)
            .help("Tick \(habit.name) for today")
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    hidden = TodayUsualSkipDay.hiding(habit.id, today: today, in: hidden)
                }
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Hide this hint for \(habit.name) until tomorrow, here and on Today")
            .accessibilityLabel("Hide the skip day hint for \(habit.name)")
        }
        .help("Over the last \(HabitMostMissed.weeks) weeks you missed \(habit.name) on \(item.missed) of \(item.scheduled) \(days), more than any other day. Tick it to make this one count.")
        .accessibilityElement(children: .contain)
    }
}

/// The checkbox under "Today's habits" in "Customise the welcome screen".
struct WelcomeUsualSkipDaySettings: View {
    @AppStorage(WelcomeUsualSkipDay.key) private var isOn = false

    var body: some View {
        Toggle(isOn: $isOn) {
            Label("Usual skip day hint under the habits", systemImage: "calendar.badge.exclamationmark")
        }
        .help("On the weekday you skip most for a habit, a line under the habits says so, like \u{201C}Fridays are your usual skip day for Gym\u{201D}, with \u{201C}Tick it\u{201D} and \u{00D7} to hide it until tomorrow (here and on Today). Worked out on this Mac from the last 12 weeks; nothing is sent anywhere.")
    }
}

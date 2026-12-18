import SwiftUI

// Usual skip day on Today (11 Dec 2026).
// A small hint at the bottom of the Habits panel on the Today screen when today is the
// weekday you skip most for a habit that's still to do: "Fridays are your usual skip day
// for Gym (4 of 12 missed)". It uses the same 12-week count as the "Most missed" line in
// each habit's month calendar (Views/HabitMostMissed.swift), and only speaks up when today
// is the one day that clearly stands out (missed at least twice, more than every other day).
// The hint goes away as soon as you tick the habit, and x hides it for the rest of today.
// Switch: Settings, General, "Habits": "Usual skip day hint on Today"
// (UserDefaults today.habits.usualSkipDay, off at first).
// Worked out from the habit's ticks on this Mac; nothing new is sent anywhere. Tap In is untouched.

enum TodayUsualSkipDay {
    static let onKey = "today.habits.usualSkipDay"
    /// Hints closed today, as "yyyy-MM-dd|habit id" separated by commas. Old days are dropped when one is added.
    static let hiddenKey = "today.habits.usualSkipDay.hidden"

    /// One habit whose usual skip day is today.
    struct Item: Identifiable {
        let habit: Habit
        let missed: Int
        let scheduled: Int
        var id: UUID { habit.id }
    }

    /// The missed count when today is this habit's single most-missed weekday, otherwise nil.
    static func todayIsSkipDay(_ habit: Habit, today: Date = Date()) -> HabitMostMissed.DayCount? {
        guard !habit.archived, habit.weekdays.count >= 2, habit.isScheduled(on: today) else { return nil }
        let days = HabitMostMissed.counts(habit, today: today).days
        guard days.reduce(0, { $0 + $1.scheduled }) >= 4,
              let most = days.map(\.missed).max(), most >= 2 else { return nil }
        let top = days.filter { $0.missed == most }
        guard top.count == 1, let day = top.first, day.weekday == Day.weekday(today) else { return nil }
        return day
    }

    /// Habits due today, not yet ticked and not closed, whose usual skip day is today.
    @MainActor
    static func items(_ store: AppStore, hidden: String, today: Date = Date()) -> [Item] {
        store.habits(scheduledOn: today).compactMap { habit in
            guard !habit.isDone(on: today),
                  !isHidden(habit.id, today: today, in: hidden),
                  let day = todayIsSkipDay(habit, today: today) else { return nil }
            return Item(habit: habit, missed: day.missed, scheduled: day.scheduled)
        }
    }

    static func isHidden(_ id: UUID, today: Date, in hidden: String) -> Bool {
        hidden.split(separator: ",").contains { $0 == "\(Day.key(today))|\(id.uuidString)" }
    }

    /// The hidden list with this habit added for today, keeping only today's entries.
    static func hiding(_ id: UUID, today: Date, in hidden: String) -> String {
        let todayKey = Day.key(today)
        var kept = hidden.split(separator: ",").map(String.init).filter { $0.hasPrefix(todayKey + "|") }
        kept.append("\(todayKey)|\(id.uuidString)")
        return kept.joined(separator: ",")
    }
}

/// The hint rows at the bottom of Today's Habits panel. Shows nothing when switched off
/// or when today isn't anyone's usual skip day.
struct TodayUsualSkipDayLine: View {
    @EnvironmentObject var store: AppStore
    @AppStorage(TodayUsualSkipDay.onKey) private var isOn = false
    @AppStorage(TodayUsualSkipDay.hiddenKey) private var hidden = ""

    var body: some View {
        if isOn {
            let today = Date()
            let items = TodayUsualSkipDay.items(store, hidden: hidden, today: today)
            if !items.isEmpty {
                let days = HabitMostMissed.plural(Day.weekday(today))
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(items) { item in
                        row(item, days: days, today: today)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private func row(_ item: TodayUsualSkipDay.Item, days: String, today: Date) -> some View {
        let habit = item.habit
        return HStack(spacing: 6) {
            Image(systemName: "calendar.badge.exclamationmark")
                .foregroundStyle(Theme.ember)
            Text("\(days) are your usual skip day for \(habit.name)")
                .font(.callout)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(item.missed) of \(item.scheduled) missed")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: 6)
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    hidden = TodayUsualSkipDay.hiding(habit.id, today: today, in: hidden)
                }
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Hide this hint for \(habit.name) until tomorrow")
            .accessibilityLabel("Hide the skip day hint for \(habit.name)")
        }
        .help("Over the last \(HabitMostMissed.weeks) weeks you missed \(habit.name) on \(item.missed) of \(item.scheduled) \(days), more than any other day. Tick it to make this one count.")
        .accessibilityElement(children: .contain)
    }
}

/// The checkbox in Settings, General, "Habits".
struct TodayUsualSkipDaySettings: View {
    @AppStorage(TodayUsualSkipDay.onKey) private var isOn = false

    var body: some View {
        Toggle("Usual skip day hint on Today", isOn: $isOn)
            .help("On the weekday you skip most for a habit, the Habits panel on the Today screen says so, like \u{201C}Fridays are your usual skip day for Gym\u{201D}, until you tick it. Worked out on this Mac from the last 12 weeks; nothing is sent anywhere.")
    }
}

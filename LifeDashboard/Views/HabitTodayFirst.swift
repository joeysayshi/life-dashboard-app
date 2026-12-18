import SwiftUI

// Today first on the Habits screen (7 Dec 2026).
// When it's on, the habit cards are grouped by what today needs: the ones still
// to do today at the top, then the ones already done today, then the ones that
// aren't on today's schedule. Each group gets a small heading with a count.
// Switch: the "Today first" toggle in the Habits page header
// (UserDefaults habits.todayFirst, on). Off brings back the old single list.
// Only changes the order on screen; no habit data is changed or stored.

enum HabitTodayFirst {
    static let onKey = "habits.todayFirst"

    /// One group of habit cards with its heading.
    struct Group: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let tint: Color
        let habits: [Habit]
    }

    /// Splits the active habits into "To do today", "Done today" and "Not today",
    /// keeping each group in the order the habits were made. Empty groups are left out.
    @MainActor
    static func groups(_ active: [Habit], scheduledToday: [Habit], on date: Date = Date()) -> [Group] {
        let todayIDs = Set(scheduledToday.map(\.id))
        var toDo: [Habit] = []
        var done: [Habit] = []
        var notToday: [Habit] = []
        for habit in active {
            if habit.isDone(on: date) {
                done.append(habit)
            } else if todayIDs.contains(habit.id) {
                toDo.append(habit)
            } else {
                notToday.append(habit)
            }
        }
        let all = [
            Group(id: "todo", title: "To do today", symbol: "circle", tint: Theme.accent, habits: toDo),
            Group(id: "done", title: "Done today", symbol: "checkmark.circle.fill", tint: Color.green, habits: done),
            Group(id: "rest", title: "Not today", symbol: "moon.zzz", tint: Color.secondary, habits: notToday)
        ]
        return all.filter { !$0.habits.isEmpty }
    }
}

/// The small heading above each group of habit cards.
struct HabitTodayFirstHeader: View {
    let group: HabitTodayFirst.Group
    /// True when nothing is left to do today, so the "Done today" heading can say so.
    var allDone: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: group.symbol)
                .foregroundStyle(group.tint)
            Text(group.title)
                .font(.headline)
            Text("\(group.habits.count)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if allDone && group.id == "done" {
                Text("· all done for today")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }
}

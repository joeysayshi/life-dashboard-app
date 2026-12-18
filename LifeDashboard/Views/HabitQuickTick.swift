import SwiftUI

// Quick ticks on the Habits screen (11 Dec 2026).
// Works with "Today first" (HabitTodayFirst.swift): each card in the "To do today"
// group gets a big round tick button on its left, so a habit is done in one click
// and the card drops down to "Done today". A short line under the page header says
// how today is going ("Nice, 3 of 4 done") with a thin bar.
// Switch: the "Quick ticks" toggle in the Habits page header, shown while Today first
// is on (UserDefaults habits.quickTick, on). Ticking uses the same store.toggleHabit
// as the week circles, so nothing new is stored or sent anywhere.

enum HabitQuickTick {
    static let onKey = "habits.quickTick"

    /// The friendly line under the header for how many of today's habits are done.
    static func cheer(done: Int, total: Int) -> String {
        if total == 0 { return "Nothing on today's schedule." }
        if done >= total { return total == 1 ? "All done for today. Nice." : "All \(total) done for today. Lovely." }
        if done == 0 { return total == 1 ? "1 to do today. One click and it's done." : "\(total) to do today. Tick one off to start." }
        let left = total - done
        if left == 1 { return "Nice, \(done) of \(total) done. Just one to go." }
        return "Nice, \(done) of \(total) done."
    }
}

/// The big round tick button on a "To do today" card.
struct HabitQuickTickButton: View {
    @EnvironmentObject var store: AppStore
    let habit: Habit
    @State private var hovering = false

    var body: some View {
        let done = habit.isDone(on: Date())
        Button {
            withAnimation(.easeOut(duration: 0.25)) {
                store.toggleHabit(habit.id, on: Date())
            }
        } label: {
            ZStack {
                Circle()
                    .fill(done ? habit.area.color : habit.area.color.opacity(hovering ? 0.18 : 0.08))
                Circle()
                    .strokeBorder(done ? Color.clear : habit.area.color.opacity(hovering ? 0.9 : 0.55), lineWidth: 2)
                Image(systemName: "checkmark")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(done ? Color.white : habit.area.color.opacity(hovering ? 1 : 0.6))
            }
            .frame(width: 52, height: 52)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(done ? "Untick \(habit.name) for today" : "Done \(habit.name) today")
        .accessibilityLabel(done ? "Untick \(habit.name) for today" : "Mark \(habit.name) done today")
    }
}

/// "Nice, 3 of 4 done" with a thin bar, under the Habits page header.
struct HabitTodayProgressLine: View {
    let done: Int
    let total: Int

    var body: some View {
        let fraction = total == 0 ? 0 : min(1, Double(done) / Double(total))
        let finished = total > 0 && done >= total
        HStack(spacing: 12) {
            Image(systemName: finished ? "checkmark.seal.fill" : "sparkles")
                .foregroundStyle(finished ? Color.green : Theme.accent)
            Text(HabitQuickTick.cheer(done: done, total: total))
                .font(.callout.weight(.medium))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    Capsule()
                        .fill(finished ? Color.green : Theme.accent)
                        .frame(width: max(0, geo.size.width * fraction))
                }
            }
            .frame(width: 140, height: 6)
            .animation(.easeOut(duration: 0.25), value: fraction)
            Spacer()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HabitQuickTick.cheer(done: done, total: total))
    }
}

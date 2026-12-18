import SwiftUI

// Missed yesterday on the Habits screen (11 Dec 2026).
// When it's on, a habit card whose scheduled day yesterday wasn't ticked shows a
// small amber note: "Missed yesterday (Wednesday)" with a one-click "I did it" to
// fix the record (for when you did it but forgot to tick), and an x to leave it as
// missed and hide the note. It also says what the streak would be once fixed.
// Switch: the "Missed yesterday" toggle in the Habits page header
// (UserDefaults habits.missedYesterday, off at first). Notes you close are
// remembered for that day only (UserDefaults habits.missedYesterday.dismissed).
// "I did it" uses the same store.toggleHabit as the week circles, so nothing new
// is stored or sent anywhere.

enum HabitMissedYesterday {
    static let onKey = "habits.missedYesterday"
    static let dismissedKey = "habits.missedYesterday.dismissed"

    /// Yesterday's date if the habit was scheduled then, existed then, and wasn't ticked.
    static func missedDay(_ habit: Habit, today: Date = Date()) -> Date? {
        let yesterday = Day.adding(-1, to: Day.start(today))
        guard habit.isScheduled(on: yesterday),
              !habit.isDone(on: yesterday),
              yesterday >= Day.start(habit.createdAt) else { return nil }
        return yesterday
    }

    /// The live streak the habit would have if yesterday were ticked.
    static func streakIfFixed(_ habit: Habit, day: Date, today: Date = Date()) -> Int {
        var copy = habit
        copy.completions.insert(Day.key(day))
        return copy.streak(asOf: today)
    }

    /// One remembered "leave it as missed" looks like "<habit id>@<day key>".
    private static func entry(_ id: UUID, _ day: Date) -> String {
        "\(id.uuidString)@\(Day.key(day))"
    }

    static func isDismissed(_ id: UUID, day: Date, in stored: String) -> Bool {
        stored.split(separator: ",").contains { String($0) == entry(id, day) }
    }

    /// Adds this habit's note to the closed list, dropping any from other days.
    static func dismissing(_ id: UUID, day: Date, in stored: String) -> String {
        let suffix = "@\(Day.key(day))"
        var kept = stored.split(separator: ",").map(String.init).filter { $0.hasSuffix(suffix) }
        let new = entry(id, day)
        if !kept.contains(new) { kept.append(new) }
        return kept.joined(separator: ",")
    }
}

/// The amber "Missed yesterday" note at the bottom of a habit card.
/// Shows nothing when yesterday wasn't missed or the note was closed.
struct HabitMissedYesterdayNote: View {
    @EnvironmentObject var store: AppStore
    let habit: Habit
    @AppStorage(HabitMissedYesterday.dismissedKey) private var dismissed = ""

    var body: some View {
        if let day = HabitMissedYesterday.missedDay(habit),
           !HabitMissedYesterday.isDismissed(habit.id, day: day, in: dismissed) {
            let fixed = HabitMissedYesterday.streakIfFixed(habit, day: day)
            let dayName = day.formatted(.dateTime.weekday(.wide))
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(Theme.ember)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Missed yesterday (\(dayName))")
                        .font(.callout.weight(.medium))
                    Text(fixed > 1
                         ? "Did it but forgot to tick? Fixing it makes your streak \(fixed) days."
                         : "Did it but forgot to tick? Fix the record in one click.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    withAnimation(.easeOut(duration: 0.25)) {
                        store.toggleHabit(habit.id, on: day)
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
                        dismissed = HabitMissedYesterday.dismissing(habit.id, day: day, in: dismissed)
                    }
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Leave it as missed and hide this note")
                .accessibilityLabel("Leave it as missed")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.ember.opacity(0.10))
            )
            .transition(.opacity)
        }
    }
}

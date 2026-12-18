import SwiftUI

// Most missed weekday (11 Dec 2026).
// One line in each habit's month calendar on the Habits screen, under "Longest runs",
// saying which weekday you skip most over the last 12 weeks: "Most missed: Fridays,
// 4 of 12 missed". Hover it for every scheduled weekday's count. When nothing was
// missed it says so instead. It only shows for habits on two or more weekdays, and only
// when one or two days clearly stand out (missed at least twice, more than the rest).
// Switch: Settings, General, "Habits" (UserDefaults habitCalendar.mostMissed, on at first).
// Worked out from the habit's ticks on this Mac; nothing is stored or sent anywhere.

enum HabitMostMissed {
    static let onKey = "habitCalendar.mostMissed"
    /// How far back to look.
    static let weeks = 12

    /// Missed and scheduled counts for one weekday (1 = Sunday ... 7 = Saturday).
    struct DayCount: Hashable {
        var weekday: Int
        var missed: Int
        var scheduled: Int
    }

    /// What the line says, or nil when there's nothing worth saying.
    struct Summary {
        var allClear: Bool
        var text: String
        var detail: String
    }

    /// "Fridays", from the system's weekday names.
    static func plural(_ weekday: Int) -> String {
        let names = Day.calendar.weekdaySymbols
        guard weekday >= 1, weekday <= names.count else { return "" }
        return names[weekday - 1] + "s"
    }

    /// Counts per scheduled weekday, from the later of 12 weeks ago and the habit's first day,
    /// up to yesterday (today isn't over yet, so it never counts as missed).
    static func counts(_ habit: Habit, today: Date = Date()) -> (days: [DayCount], since: Date?) {
        let end = Day.adding(-1, to: Day.start(today))
        let windowStart = Day.adding(-(weeks * 7), to: Day.start(today))
        let first = HabitStreaks.firstDay(habit)
        let start = max(windowStart, first)
        var table: [Int: DayCount] = [:]
        for weekday in habit.weekdays { table[weekday] = DayCount(weekday: weekday, missed: 0, scheduled: 0) }
        var date = start
        while date <= end {
            let weekday = Day.weekday(date)
            if habit.isScheduled(on: date), var count = table[weekday] {
                count.scheduled += 1
                if !habit.isDone(on: date) { count.missed += 1 }
                table[weekday] = count
            }
            date = Day.adding(1, to: date)
        }
        // Weekdays in the system's week order.
        let order = (0..<7).map { (Day.calendar.firstWeekday - 1 + $0) % 7 + 1 }
        let days = order.compactMap { table[$0] }
        return (days, first > windowStart ? first : nil)
    }

    static func summary(_ habit: Habit, today: Date = Date()) -> Summary? {
        guard !habit.archived, habit.weekdays.count >= 2 else { return nil }
        let (days, since) = counts(habit, today: today)
        let scheduledTotal = days.reduce(0) { $0 + $1.scheduled }
        guard scheduledTotal >= 4 else { return nil }
        let period = since.map { "since \($0.formatted(.dateTime.day().month(.abbreviated)))" }
            ?? "in the last \(weeks) weeks"
        let detail = days.map { day in
            "\(Day.calendar.shortWeekdaySymbols[day.weekday - 1]): \(day.missed) of \(day.scheduled) missed"
        }.joined(separator: ", ")

        let missedTotal = days.reduce(0) { $0 + $1.missed }
        if missedTotal == 0 {
            return Summary(allClear: true, text: "No missed days \(period).", detail: detail)
        }
        // The day (or two days) missed most, by count, then by share of times scheduled.
        guard let most = days.map(\.missed).max(), most >= 2 else { return nil }
        let top = days.filter { $0.missed == most }
        guard top.count <= 2, top.count < days.count else { return nil }
        let text: String
        if top.count == 1, let day = top.first {
            text = "Most missed: \(plural(day.weekday)), \(day.missed) of \(day.scheduled) \(period)"
        } else {
            text = "Most missed: \(plural(top[0].weekday)) and \(plural(top[1].weekday)), \(most) times each \(period)"
        }
        return Summary(allClear: false, text: text, detail: detail)
    }
}

/// The line itself, for the records side of the month calendar. Shows nothing when switched off
/// or when no day stands out.
struct HabitMostMissedLine: View {
    let habit: Habit
    @AppStorage(HabitMostMissed.onKey) private var isOn = true

    var body: some View {
        if isOn, let summary = HabitMostMissed.summary(habit) {
            HStack(spacing: 6) {
                Image(systemName: summary.allClear ? "checkmark.seal.fill" : "calendar.badge.exclamationmark")
                    .foregroundStyle(summary.allClear ? habit.area.color : Theme.ember)
                Text(summary.text)
                    .font(.callout)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .help(summary.detail)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(summary.text) \(summary.detail)")
        }
    }
}

/// The checkbox in Settings, General, "Habits".
struct HabitMostMissedSettings: View {
    @AppStorage(HabitMostMissed.onKey) private var isOn = true

    var body: some View {
        Toggle("Most missed weekday in each habit's month calendar", isOn: $isOn)
            .help("The calendar on each habit card says which weekday you skip most over the last 12 weeks, like \u{201C}Most missed: Fridays\u{201D}. Hover it for every day's count. Worked out on this Mac; nothing is sent anywhere.")
    }
}

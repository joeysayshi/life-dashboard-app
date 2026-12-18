import SwiftUI

// Habit streak calendar (22 Nov). A month grid for each habit on the Habits screen, opened with
// the calendar button on the habit's card, with its streak records: best run ever, the live run,
// this month, and the three longest runs. Click a day to fix the record, like the heatmap does.
// Which cards are open is kept on this Mac (UserDefaults habitCalendar.open, a comma list of
// habit ids); habitCalendar.on (default on) shows the calendar buttons at all. Nothing goes online.

/// One unbroken run of scheduled days done. Rest days (days the habit isn't scheduled) don't break it.
struct HabitStreakRun: Hashable {
    var start: Date
    var end: Date
    var length: Int

    /// "22 Nov", or "3 Oct – 23 Oct", with the year when it isn't this year.
    var rangeText: String {
        let thisYear = Day.calendar.component(.year, from: Date())
        func text(_ date: Date) -> String {
            if Day.calendar.component(.year, from: date) == thisYear {
                return date.formatted(.dateTime.day().month(.abbreviated))
            }
            return date.formatted(.dateTime.day().month(.abbreviated).year())
        }
        if Day.isSameDay(start, end) { return text(start) }
        return "\(text(start)) – \(text(end))"
    }
}

/// Streak sums for one habit, worked out from its ticks. Same rule as Habit.streak:
/// an unfinished today doesn't break the live run until the day is over.
enum HabitStreaks {
    /// The first day worth looking at: when the habit was made, or its earliest tick if that's older.
    static func firstDay(_ habit: Habit) -> Date {
        let created = Day.start(habit.createdAt)
        if let earliest = habit.completions.compactMap({ Day.date(fromKey: $0) }).min(), earliest < created {
            return Day.start(earliest)
        }
        return created
    }

    /// Every run between `from` and `to` (both included), oldest first. Up to ten years back.
    static func runs(_ habit: Habit, from: Date? = nil, to today: Date = Date()) -> [HabitStreakRun] {
        guard !habit.weekdays.isEmpty else { return [] }
        let end = Day.start(today)
        var date = Day.start(from ?? firstDay(habit))
        if Day.daysBetween(date, end) > 3650 { date = Day.adding(-3650, to: end) }
        var runs: [HabitStreakRun] = []
        var current: HabitStreakRun? = nil
        while date <= end {
            if habit.isScheduled(on: date) {
                if habit.isDone(on: date) {
                    if var run = current {
                        run.end = date
                        run.length += 1
                        current = run
                    } else {
                        current = HabitStreakRun(start: date, end: date, length: 1)
                    }
                } else if !Day.isSameDay(date, end) {
                    if let run = current { runs.append(run) }
                    current = nil
                }
            }
            date = Day.adding(1, to: date)
        }
        if let run = current { runs.append(run) }
        return runs
    }

    /// The longest run ever (the most recent one when two are equally long).
    static func best(_ habit: Habit, asOf today: Date = Date()) -> HabitStreakRun? {
        runs(habit, to: today).reduce(nil as HabitStreakRun?) { found, run in
            guard let found else { return run }
            return run.length >= found.length ? run : found
        }
    }
}

/// Small settings for the calendar, kept in UserDefaults.
enum HabitCalendarPrefs {
    static let onKey = "habitCalendar.on"
    static let openKey = "habitCalendar.open"

    static func isOpen(_ id: UUID, in list: String) -> Bool {
        list.split(separator: ",").contains { $0 == Substring(id.uuidString) }
    }

    static func toggled(_ id: UUID, in list: String) -> String {
        var ids = list.split(separator: ",").map(String.init)
        if let index = ids.firstIndex(of: id.uuidString) {
            ids.remove(at: index)
        } else {
            ids.append(id.uuidString)
        }
        return ids.joined(separator: ",")
    }
}

// MARK: - Calendar

struct HabitMonthCalendar: View {
    @EnvironmentObject var store: AppStore
    var habit: Habit
    @State private var monthsBack = 0

    private let cell: CGFloat = 30
    private let gap: CGFloat = 4

    private var calendar: Calendar { Day.calendar }

    private func monthStart(of date: Date) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? Day.start(date)
    }

    private func shownMonth() -> Date {
        let thisMonth = monthStart(of: Date())
        return calendar.date(byAdding: .month, value: -monthsBack, to: thisMonth) ?? thisMonth
    }

    /// How far back ‹ can go: the month of the habit's first day.
    private func maxBack() -> Int {
        let first = monthStart(of: HabitStreaks.firstDay(habit))
        return max(0, calendar.dateComponents([.month], from: first, to: monthStart(of: Date())).month ?? 0)
    }

    /// The shown month as rows of seven (nil outside the month), starting on the system's first weekday.
    private func rows(for start: Date) -> [[Date?]] {
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        let lead = (Day.weekday(start) - calendar.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: lead)
        for offset in 0..<count { cells.append(Day.adding(offset, to: start)) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<($0 + 7)]) }
    }

    private var weekdayOrder: [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }

    var body: some View {
        let today = Day.start(Date())
        let firstDay = HabitStreaks.firstDay(habit)
        let month = shownMonth()
        let monthEnd = Day.adding((calendar.range(of: .day, in: .month, for: month)?.count ?? 30) - 1, to: month)
        let allRuns = HabitStreaks.runs(habit, to: today)
        let best = HabitStreaks.best(habit, asOf: today)
        let top = Array(allRuns.sorted { $0.length == $1.length ? $0.end > $1.end : $0.length > $1.length }.prefix(3))
        let live = habit.streak(asOf: today)
        let stats = monthStats(month: month, end: min(monthEnd, today), firstDay: firstDay)
        let monthRuns = HabitStreaks.runs(habit, from: month, to: min(monthEnd, today))
        let monthBest = monthRuns.map(\.length).max() ?? 0

        HStack(alignment: .top, spacing: 28) {
            // The month grid.
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Button {
                        monthsBack += 1
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .disabled(monthsBack >= maxBack())
                    .help("The month before")
                    Text(month.formatted(.dateTime.month(.wide).year()))
                        .font(.callout.weight(.medium))
                        .frame(minWidth: 116)
                    Button {
                        monthsBack -= 1
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.borderless)
                    .disabled(monthsBack == 0)
                    .help("The month after")
                    Spacer(minLength: 4)
                    if monthsBack > 0 {
                        Button("This month") { monthsBack = 0 }
                            .buttonStyle(.borderless)
                            .font(.caption)
                    }
                }
                .frame(width: cell * 7 + gap * 6)

                HStack(spacing: gap) {
                    ForEach(weekdayOrder, id: \.self) { weekday in
                        Text(calendar.veryShortWeekdaySymbols[weekday - 1])
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: cell)
                    }
                }
                VStack(spacing: gap) {
                    ForEach(Array(rows(for: month).enumerated()), id: \.offset) { _, row in
                        HStack(spacing: gap) {
                            ForEach(0..<7, id: \.self) { index in
                                if let date = row[index] {
                                    dayCell(date, today: today, firstDay: firstDay, best: best)
                                } else {
                                    Color.clear.frame(width: cell, height: cell)
                                }
                            }
                        }
                    }
                }
                legend
            }

            // The records.
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    recordTile("Best ever", value: dayCount(best?.length ?? 0),
                               detail: best?.rangeText ?? "Not yet", color: Theme.ember)
                    recordTile("Live streak", value: dayCount(live),
                               detail: live == 0 ? "Starts with a tick" : "Going now", color: .primary)
                    recordTile(monthsBack == 0 ? "This month" : month.formatted(.dateTime.month(.wide)),
                               value: stats.scheduled == 0 ? "–" : "\(stats.done) of \(stats.scheduled)",
                               detail: stats.scheduled == 0 ? "Nothing due yet"
                                   : "\(Int((Double(stats.done) / Double(stats.scheduled) * 100).rounded()))%, best run \(monthBest)",
                               color: .primary)
                }

                if let message = recordMessage(live: live, best: best?.length ?? 0) {
                    HStack(spacing: 6) {
                        Image(systemName: "flame.fill")
                            .foregroundStyle(Theme.ember)
                        Text(message)
                            .font(.callout)
                    }
                }

                if !top.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Longest runs")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(Array(top.enumerated()), id: \.offset) { index, run in
                            let isLive = live > 0 && run.length == live && Day.daysBetween(run.end, today) <= 7
                                && run == allRuns.last
                            HStack(spacing: 8) {
                                Text("\(index + 1)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 14, alignment: .leading)
                                Text(dayCount(run.length))
                                    .font(.stat(13))
                                    .frame(width: 64, alignment: .leading)
                                Text(run.rangeText)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                if isLive {
                                    Text("LIVE")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(Theme.ember)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Theme.ember.opacity(0.15)))
                                }
                            }
                            .monospacedDigit()
                        }
                    }
                }

                // Which weekday is skipped most lately (Views/HabitMostMissed.swift).
                HabitMostMissedLine(habit: habit)
                // The last 52 weeks as squares (Views/HabitYear.swift; switch habits.yearGrid, on).
                HabitYearGrid(habit: habit)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private func dayCell(_ date: Date, today: Date, firstDay: Date, best: HabitStreakRun?) -> some View {
        let done = habit.isDone(on: date)
        let scheduled = habit.isScheduled(on: date)
        let future = date > today
        let isToday = Day.isSameDay(date, today)
        let missed = !done && scheduled && !future && !isToday && date >= firstDay
        let inBest = done && (best.map { $0.length >= 2 && date >= $0.start && date <= $0.end } ?? false)
        let fill: Color = done ? habit.area.color
            : missed ? Color.primary.opacity(0.13)
            : (scheduled && !future) ? Color.primary.opacity(0.06)
            : Color.primary.opacity(0.025)
        let textColor: Color = done ? .white : (future || !scheduled) ? Color.secondary.opacity(0.7) : .primary

        Button {
            store.toggleHabit(habit.id, on: date)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(fill)
                if isToday {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(done ? Color.white.opacity(0.8) : Color.primary.opacity(0.55), lineWidth: 1.5)
                }
                Text("\(calendar.component(.day, from: date))")
                    .font(.system(size: 11, weight: done ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(textColor)
                if inBest {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 6))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(3)
                }
            }
            .frame(width: cell, height: cell)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(future)
        .help(helpText(date, done: done, scheduled: scheduled, future: future, isToday: isToday, missed: missed, inBest: inBest))
        .accessibilityLabel(helpText(date, done: done, scheduled: scheduled, future: future, isToday: isToday, missed: missed, inBest: inBest))
    }

    private func helpText(_ date: Date, done: Bool, scheduled: Bool, future: Bool, isToday: Bool,
                          missed: Bool, inBest: Bool) -> String {
        let day = date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        let state: String
        if done {
            state = inBest ? "done, part of your best run" : "done"
        } else if future {
            state = scheduled ? "coming up" : "rest day"
        } else if isToday {
            state = scheduled ? "still to do today" : "rest day"
        } else if missed {
            state = "missed"
        } else {
            state = scheduled ? "before you started" : "rest day"
        }
        return future ? "\(day): \(state)" : "\(day): \(state). Click to change."
    }

    private var legend: some View {
        HStack(spacing: 12) {
            legendItem(habit.area.color, "Done")
            legendItem(Color.primary.opacity(0.13), "Missed")
            legendItem(Color.primary.opacity(0.025), "Rest day")
            HStack(spacing: 4) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(Theme.ember)
                Text("Best run")
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.top, 2)
    }

    private func legendItem(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(color)
                .frame(width: 10, height: 10)
            Text(label)
        }
    }

    private func recordTile(_ label: String, value: String, detail: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.stat(20))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func dayCount(_ count: Int) -> String {
        count == 1 ? "1 day" : "\(count) days"
    }

    private func recordMessage(live: Int, best: Int) -> String? {
        guard live > 0 else { return nil }
        if live >= best && live >= 3 { return "You're on your best run yet." }
        let gap = best - live
        if gap > 0 && gap <= 3 { return gap == 1 ? "One more day ties your record." : "\(gap) more days to tie your record." }
        return nil
    }

    /// Scheduled and done days in the shown month, up to today, from the habit's first day.
    private func monthStats(month: Date, end: Date, firstDay: Date) -> (done: Int, scheduled: Int) {
        var done = 0
        var scheduled = 0
        var date = month
        while date <= end {
            if habit.isDone(on: date) {
                done += 1
                scheduled += 1
            } else if habit.isScheduled(on: date) && date >= firstDay && !Day.isSameDay(date, Date()) {
                scheduled += 1
            }
            date = Day.adding(1, to: date)
        }
        return (done, scheduled)
    }
}

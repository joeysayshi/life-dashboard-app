import SwiftUI

// MARK: - A habit's year at a glance (overnight, 12–13 Dec)

/// Under each habit's month calendar (the calendar button on its card): the last 52 weeks as a grid
/// of small squares, one column a week, filled on the days it was done, with how many days it was done
/// in that time, the share of its scheduled days, and its best month. Switch habits.yearGrid (on), in
/// Settings, General, "Habits". Read from the habit's own record; nothing is saved or sent.
enum HabitYear {
    static let key = "habits.yearGrid"

    struct Stats {
        var done: Int
        var scheduled: Int
        var bestMonth: String?
        var percent: Int { scheduled == 0 ? 0 : Int((Double(done) / Double(scheduled) * 100).rounded()) }
    }

    /// The days from 52 weeks ago (start of that week) to today, as columns of seven.
    static func columns(today: Date = Date()) -> [[Date]] {
        let cal = Day.calendar
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? Day.start(today)
        guard let first = cal.date(byAdding: .weekOfYear, value: -51, to: thisWeek) else { return [] }
        var columns: [[Date]] = []
        var day = first
        while day <= today {
            var week: [Date] = []
            for _ in 0..<7 {
                if day <= today { week.append(day) }
                day = Day.adding(1, to: day)
            }
            columns.append(week)
        }
        return columns
    }

    static func stats(_ habit: Habit, days: [Date]) -> Stats {
        let since = Day.start(habit.createdAt)
        var done = 0, scheduled = 0
        var byMonth: [String: Int] = [:]
        for day in days where day >= since {
            let did = habit.isDone(on: day)
            if habit.isScheduled(on: day) { scheduled += 1 }
            if did {
                done += 1
                byMonth[day.formatted(.dateTime.month(.wide).year()), default: 0] += 1
            }
        }
        let best = byMonth.max { $0.value < $1.value }
        return Stats(done: done, scheduled: max(scheduled, 1), bestMonth: best.map { "\($0.key) (\($0.value) days)" })
    }
}

struct HabitYearGrid: View {
    @AppStorage(HabitYear.key) private var isOn = true
    var habit: Habit

    var body: some View {
        if isOn {
            let columns = HabitYear.columns()
            let stats = HabitYear.stats(habit, days: columns.flatMap { $0 })
            VStack(alignment: .leading, spacing: 8) {
                Text("The last year")
                    .font(.subheadline.weight(.semibold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 3) {
                        ForEach(columns.indices, id: \.self) { index in
                            VStack(spacing: 3) {
                                ForEach(columns[index], id: \.self) { day in
                                    square(day)
                                }
                            }
                        }
                    }
                }
                Text("Done on \(stats.done) day\(stats.done == 1 ? "" : "s") · \(min(100, stats.percent))% of its days" + (stats.bestMonth.map { " · best month \($0)" } ?? ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 6)
        }
    }

    private func square(_ day: Date) -> some View {
        let done = habit.isDone(on: day)
        let scheduled = habit.isScheduled(on: day) && day >= Day.start(habit.createdAt)
        return RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(done ? habit.area.color : (scheduled ? Theme.track : Theme.track.opacity(0.35)))
            .frame(width: 9, height: 9)
            .help(day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()) + (done ? ": done" : ""))
    }
}

/// Settings, General, "Habits".
struct HabitYearSettings: View {
    @AppStorage(HabitYear.key) private var isOn = true

    var body: some View {
        Toggle("A year of squares under each habit's month calendar", isOn: $isOn)
    }
}

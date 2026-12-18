import SwiftUI
import Charts

struct DayPoint: Identifiable {
    var date: Date
    var value: Double
    var id: Date { date }
}

struct SeriesPoint: Identifiable {
    var date: Date
    var value: Double
    var series: String
    var id: String { "\(series)-\(date.timeIntervalSince1970)" }
}

struct ReviewView: View {
    @EnvironmentObject var store: AppStore
    @State private var span: Span = .month
    /// Time at your desk, recorded from Tap In (TapIn/DeskTime.swift).
    @ObservedObject private var desk = DeskTime.shared

    enum Span: Int, CaseIterable, Identifiable {
        case week = 7
        case month = 30
        case quarter = 90

        var id: Int { rawValue }
        var title: String { "\(rawValue) days" }
    }

    // MARK: Numbers

    /// Days in the chosen span; `periodsBack: 1` gives the span before it.
    private func dates(periodsBack: Int = 0) -> [Date] {
        Day.last(span.rawValue, ending: Day.adding(-periodsBack * span.rawValue, to: Date()))
    }

    private func habitRate(_ dates: [Date]) -> Double? {
        var scheduled = 0.0
        var done = 0.0
        for date in dates {
            let habits = store.habits(scheduledOn: date)
            scheduled += Double(habits.count)
            done += Double(habits.filter { $0.isDone(on: date) }.count)
        }
        return scheduled == 0 ? nil : done / scheduled
    }

    private func average(_ dates: [Date], _ pick: (DayLog) -> Double?) -> Double? {
        let values = dates.compactMap { pick(store.log($0)) }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private func focusText(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        return "\((Double(minutes) / 60).trimmed) h"
    }

    private var habitDetail: String {
        guard let now = habitRate(dates()), let before = habitRate(dates(periodsBack: 1)) else { return "" }
        let change = Int(((now - before) * 100).rounded())
        if change == 0 { return "Level with the \(span.rawValue) days before" }
        return "\(abs(change)) points \(change > 0 ? "up" : "down") on the \(span.rawValue) days before"
    }

    private func percentText(_ value: Double?) -> String {
        guard let value else { return "–" }
        return "\(Int((value * 100).rounded()))%"
    }

    private func decimalText(_ value: Double?) -> String {
        guard let value else { return "–" }
        return String(format: "%.1f", value)
    }

    private func tasksDetail(_ count: Int) -> String {
        let perDay = Double(count) / Double(span.rawValue)
        return String(format: "%.1f", perDay) + " a day"
    }

    private func moodDetail(_ value: Double?) -> String {
        guard let value else { return "Nothing logged" }
        return Mood.name(Int(value.rounded())) + ", out of 5"
    }

    private func sleepText(_ value: Double?) -> String {
        guard let value else { return "–" }
        return String(format: "%.1f", value) + " h"
    }

    private func sleepDetail(_ value: Double?, target: Double) -> String {
        guard let value else { return "Nothing logged" }
        if value >= target {
            return "At or above your " + target.trimmed + " h target"
        }
        return String(format: "%.1f", target - value) + " h under target"
    }

    var body: some View {
        let days = dates()
        let rate = habitRate(days)
        let tasksDone = days.reduce(0) { $0 + store.tasksCompleted(on: $1) }
        let focus = days.reduce(0) { $0 + store.focusMinutes(on: $1) }
        let mood = average(days) { $0.mood.map { Double($0) } }
        let sleep = average(days) { $0.sleepHours }
        let sleepTarget = store.data.settings.sleepTarget

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Review", subtitle: "How the last \(span.rawValue) days actually went.") {
                    Picker("Period", selection: $span) {
                        ForEach(Span.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 260)
                }

                // Your week: Monday to Sunday in one card, with a note on Sunday evening (Views/WeeklyReview.swift).
                WeeklyReviewCard()

                // Your month: the month side by side with the months before, that Joey can read (Views/MonthlyReview.swift).
                MonthlyReviewCard()

                // Your year: the year month by month, open in December and January, with a Save to Journal on 31 Dec (Views/YearlyReview.swift).
                YearlyReviewCard()

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: Theme.gap, alignment: .top)],
                          alignment: .leading, spacing: Theme.gap) {
                    StatTile(value: percentText(rate), label: "Habits kept", detail: habitDetail)
                    StatTile(value: "\(tasksDone)", label: "Tasks finished", detail: tasksDetail(tasksDone))
                    StatTile(value: focusText(focus), label: "Focus time", detail: "\(focus / span.rawValue) min a day")
                    StatTile(value: decimalText(mood), label: "Average mood", detail: moodDetail(mood))
                    StatTile(value: sleepText(sleep), label: "Average sleep", detail: sleepDetail(sleep, target: sleepTarget))
                    if desk.isOn, let deskAverage = desk.averages(days) {
                        StatTile(value: DeskTime.text(deskAverage.home), label: "At your desk",
                                 detail: "A day on average, \(DeskTime.text(deskAverage.away)) away")
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 440), spacing: Theme.gap, alignment: .top)],
                          alignment: .leading, spacing: Theme.gap) {
                    DailyBars(
                        title: "Habits kept",
                        caption: "Share of the day's habits",
                        points: days.compactMap { date in
                            store.habitCompletion(on: date).map { DayPoint(date: date, value: $0 * 100) }
                        },
                        maxY: 100,
                        span: days
                    ) { value in
                        "\(Int(value.rounded()))%"
                    }

                    MoodEnergyChart(days: days)

                    DailyBars(
                        title: "Sleep",
                        caption: "Hours per night",
                        points: days.compactMap { date in
                            store.log(date).sleepHours.map { DayPoint(date: date, value: $0) }
                        },
                        target: sleepTarget,
                        targetLabel: "Target \(sleepTarget.trimmed) h",
                        span: days
                    ) { value in
                        "\(value.trimmed) h"
                    }

                    DailyBars(
                        title: "Tasks finished",
                        caption: "Per day",
                        points: days.compactMap { date in
                            let count = store.tasksCompleted(on: date)
                            return count == 0 ? nil : DayPoint(date: date, value: Double(count))
                        },
                        span: days,
                        wholeNumbers: true
                    ) { value in
                        "\(Int(value))"
                    }

                    ReviewFocusByArea(days: days)
                    DeskTimePanel(days: days)
                    HabitTable(days: span.rawValue)
                }

                WheelEditor()

                // Nightly recap on your phone (through ntfy; off until switched on).
                NightlyRecapPanel()
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
    }
}

// MARK: - Daily bars

/// One bar per day with a hover readout in the panel's corner.
struct DailyBars: View {
    var title: String
    var caption: String
    var points: [DayPoint]
    var color: Color = Theme.accent
    var maxY: Double? = nil
    var target: Double? = nil
    var targetLabel: String = ""
    /// The days the x-axis should span, so gaps in the data stay visible as gaps.
    var span: [Date] = []
    /// Counts of things: integer ticks only.
    var wholeNumbers: Bool = false
    var describe: (Double) -> String

    @State private var hovered: Date? = nil

    private var upper: Double {
        if let maxY { return maxY }
        let highest = max(points.map { $0.value }.max() ?? 0, target ?? 0)
        if wholeNumbers { return max(4, (highest * 1.15).rounded(.up)) }
        return max(1, highest * 1.15)
    }

    private var xDomain: ClosedRange<Date> {
        let first = span.first ?? points.first?.date ?? Day.start(Date())
        let last = span.last ?? points.last?.date ?? first
        return first...Day.adding(1, to: last)
    }

    var body: some View {
        let picked = hovered.flatMap { date in points.first { Day.isSameDay($0.date, date) } }
        Panel(title) {
            Text(picked.map { "\($0.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))): \(describe($0.value))" } ?? caption)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        } content: {
            if points.isEmpty {
                Text("Nothing logged in this period.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 170, alignment: .center)
            } else {
                Chart {
                    ForEach(points) { point in
                        BarMark(
                            x: .value("Day", point.date, unit: .day),
                            y: .value(title, point.value),
                            width: .ratio(0.62)
                        )
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3))
                        .foregroundStyle(color.opacity(picked == nil || picked?.id == point.id ? 1 : 0.45))
                    }
                    if let target {
                        RuleMark(y: .value("Target", target))
                            .foregroundStyle(Color.primary.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                            .annotation(position: .top, alignment: .trailing, spacing: 2) {
                                Text(targetLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                    }
                }
                .chartYScale(domain: 0...upper)
                .chartXScale(domain: xDomain)
                .chartXSelection(value: $hovered)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                        AxisTick()
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(wholeNumbers ? "\(Int(number.rounded()))" : number.trimmed)
                            }
                        }
                    }
                }
                .frame(height: 170)
                .accessibilityLabel("\(title) per day")
            }
        }
    }
}

// MARK: - Mood and energy

private struct MoodEnergyChart: View {
    @EnvironmentObject var store: AppStore
    var days: [Date]
    @State private var hovered: Date? = nil

    private var points: [SeriesPoint] {
        var result: [SeriesPoint] = []
        for date in days {
            let log = store.log(date)
            if let mood = log.mood {
                result.append(SeriesPoint(date: date, value: Double(mood), series: "Mood"))
            }
            if let energy = log.energy {
                result.append(SeriesPoint(date: date, value: Double(energy), series: "Energy"))
            }
        }
        return result
    }

    var body: some View {
        let points = self.points
        let pickedDay = hovered.map { Day.start($0) }
        let pickedLog = pickedDay.map { store.log($0) }

        Panel("Mood and energy") {
            Text(readout(day: pickedDay, log: pickedLog))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        } content: {
            if points.isEmpty {
                Text("Check in on the Today screen to build this up.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 170, alignment: .center)
            } else {
                Chart {
                    ForEach(points) { point in
                        LineMark(
                            x: .value("Day", point.date, unit: .day),
                            y: .value("Level", point.value),
                            series: .value("Series", point.series)
                        )
                        .foregroundStyle(by: .value("Series", point.series))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                    }
                    if let pickedDay {
                        RuleMark(x: .value("Day", pickedDay, unit: .day))
                            .foregroundStyle(Color.primary.opacity(0.25))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                    }
                }
                .chartForegroundStyleScale(["Mood": Theme.seriesA, "Energy": Theme.seriesB])
                .chartYScale(domain: 0.5...5.5)
                .chartXSelection(value: $hovered)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                        AxisTick()
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: [1, 3, 5])
                }
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 170)
                .accessibilityLabel("Mood and energy per day")
            }
        }
    }

    private func readout(day: Date?, log: DayLog?) -> String {
        guard let day, let log else { return "1 low to 5 high" }
        let label = day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let mood = log.mood.map { "mood \($0)" } ?? "no mood"
        let energy = log.energy.map { "energy \($0)" } ?? "no energy"
        return "\(label): \(mood), \(energy)"
    }
}

// MARK: - Focus by area

private struct ReviewFocusByArea: View {
    @EnvironmentObject var store: AppStore
    var days: [Date]

    private struct Row: Identifiable {
        var title: String
        var color: Color
        var minutes: Int
        var id: String { title }
    }

    private var rows: [Row] {
        guard let first = days.first, let last = days.last else { return [] }
        let end = Day.adding(1, to: last)
        let sessions = store.data.focus.filter { $0.start >= first && $0.start < end }
        var result: [Row] = []
        for area in LifeArea.allCases {
            let minutes = sessions.filter { $0.area == area }.reduce(0) { $0 + $1.minutes }
            if minutes > 0 {
                result.append(Row(title: area.title, color: area.color, minutes: minutes))
            }
        }
        let loose = sessions.filter { $0.area == nil }.reduce(0) { $0 + $1.minutes }
        if loose > 0 {
            result.append(Row(title: "No area", color: Color.secondary, minutes: loose))
        }
        return result.sorted { $0.minutes > $1.minutes }
    }

    private func text(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        return "\((Double(minutes) / 60).trimmed) h"
    }

    var body: some View {
        let data = rows
        Panel("Where focus went") {
            Text("By life area")
                .font(.callout)
                .foregroundStyle(.secondary)
        } content: {
            if data.isEmpty {
                Text("Run the focus timer to see where your attention goes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 170, alignment: .center)
            } else {
                let longest = Double(data.map { $0.minutes }.max() ?? 1)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 11) {
                    ForEach(data) { row in
                        GridRow {
                            Text(row.title)
                                .lineLimit(1)
                            ProgressBar(progress: Double(row.minutes) / longest, color: row.color, height: 6)
                                .frame(minWidth: 80)
                            Text(text(row.minutes))
                                .font(.stat(13))
                                .gridColumnAlignment(.trailing)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Habit table

private struct HabitTable: View {
    @EnvironmentObject var store: AppStore
    var days: Int

    private struct Row: Identifiable {
        var habit: Habit
        var rate: Double
        var id: UUID { habit.id }
    }

    var body: some View {
        let rows = store.activeHabits
            .map { Row(habit: $0, rate: $0.rate(days: days)) }
            .sorted { $0.rate > $1.rate }
        Panel("Habit by habit") {
            Text("Kept, of days scheduled")
                .font(.callout)
                .foregroundStyle(.secondary)
        } content: {
            if rows.isEmpty {
                Text("No habits yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 170, alignment: .center)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 11) {
                    ForEach(rows) { row in
                        GridRow {
                            HStack(spacing: 8) {
                                Image(systemName: row.habit.symbol)
                                    .foregroundStyle(row.habit.area.color)
                                    .frame(width: 18)
                                Text(row.habit.name)
                                    .lineLimit(1)
                            }
                            ProgressBar(progress: row.rate, color: row.habit.area.color, height: 6)
                                .frame(minWidth: 80)
                            Text("\(Int((row.rate * 100).rounded()))%")
                                .font(.stat(13))
                                .gridColumnAlignment(.trailing)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Life wheel

private struct WheelEditor: View {
    @EnvironmentObject var store: AppStore

    private var insight: String {
        let rated = LifeArea.allCases.filter { store.wheelScore($0) > 0 }
        guard rated.count >= 2,
              let lowest = rated.min(by: { store.wheelScore($0) < store.wheelScore($1) }),
              let highest = rated.max(by: { store.wheelScore($0) < store.wheelScore($1) })
        else {
            return "Score each area from 1 to 10. There's no right shape, just an honest one."
        }
        if store.wheelScore(lowest) == store.wheelScore(highest) {
            return "Everything sits at \(store.wheelScore(lowest)). Evenly balanced."
        }
        let goals = store.activeGoals.filter { $0.area == lowest }.count
        let follow = goals == 0
            ? "You have no goal there yet."
            : "You have \(goals) \(goals == 1 ? "goal" : "goals") working on it."
        return "\(lowest.title) is lowest at \(store.wheelScore(lowest)), \(highest.title) highest at \(store.wheelScore(highest)). \(follow)"
    }

    private func updatedLabel(_ date: Date) -> String {
        let label = Day.relativeLabel(date)
        return ["Today", "Yesterday", "Tomorrow"].contains(label) ? label.lowercased() : label
    }

    var body: some View {
        Panel("Life balance") {
            if let updated = store.data.wheelUpdatedAt {
                Text("Updated \(updatedLabel(updated))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                Text(insight)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .center, spacing: 32) {
                    LifeWheel(scores: store.wheelScores)
                        .frame(width: 290, height: 290)
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                        ForEach(LifeArea.allCases) { area in
                            GridRow {
                                SymbolBadge(symbol: area.symbol, color: area.color, size: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(area.title)
                                    Text(area.prompt)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Slider(
                                    value: Binding(
                                        get: { Double(store.wheelScore(area)) },
                                        set: { store.setWheelScore(area, Int($0.rounded())) }
                                    ),
                                    in: 0...10,
                                    step: 1
                                )
                                .frame(minWidth: 160, maxWidth: 280)
                                .tint(area.color)
                                .accessibilityLabel("\(area.title) score")
                                Text(store.wheelScore(area) == 0 ? "–" : "\(store.wheelScore(area))")
                                    .font(.stat(15))
                                    .frame(width: 24, alignment: .trailing)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

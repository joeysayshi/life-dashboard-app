import SwiftUI

struct HabitsView: View {
    @EnvironmentObject var store: AppStore
    @State private var editing: Habit? = nil
    @State private var showArchived = false
    // Habit streak calendar: shows the calendar button on each card (HabitCalendar.swift).
    @AppStorage(HabitCalendarPrefs.onKey) private var calendarsOn = true
    // Today first: groups the cards into to do / done / not today (HabitTodayFirst.swift).
    @AppStorage(HabitTodayFirst.onKey) private var todayFirst = true
    // Quick ticks: a big tick button on "To do today" cards and a progress line (HabitQuickTick.swift).
    @AppStorage(HabitQuickTick.onKey) private var quickTick = true
    // Missed yesterday: a note with "I did it" on cards whose day yesterday wasn't ticked (HabitMissedYesterday.swift).
    @AppStorage(HabitMissedYesterday.onKey) private var missedYesterday = false

    private var active: [Habit] { store.activeHabits }
    private var archived: [Habit] { store.data.habits.filter { $0.archived } }

    /// Completed over scheduled across all active habits for the last `days` days.
    private func completion(days: Int) -> Double? {
        var scheduled = 0
        var done = 0
        for date in Day.last(days) {
            for habit in active where habit.isScheduled(on: date) {
                if date < Day.start(habit.createdAt) && !habit.isDone(on: date) { continue }
                scheduled += 1
                if habit.isDone(on: date) { done += 1 }
            }
        }
        return scheduled == 0 ? nil : Double(done) / Double(scheduled)
    }

    private func percent(_ value: Double?) -> String {
        guard let value else { return "–" }
        return "\(Int((value * 100).rounded()))%"
    }

    var body: some View {
        let today = Date()
        let scheduled = store.habits(scheduledOn: today)
        let doneToday = scheduled.filter { $0.isDone(on: today) }.count
        let best = active.map { ($0.streak(asOf: today), $0.name) }.max { $0.0 < $1.0 }
        let record = active.compactMap { habit in HabitStreaks.best(habit, asOf: today).map { ($0.length, habit.name) } }
            .max { $0.0 < $1.0 }

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Habits", subtitle: "Small things, most days. Click any square to fix the record.") {
                    if !active.isEmpty {
                        Toggle("Today first", isOn: $todayFirst)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .help("Put the habits still to do today at the top, then the ones done today, then the rest")
                        if todayFirst {
                            Toggle("Quick ticks", isOn: $quickTick)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .help("A big tick button on each habit still to do today, and a line saying how today is going")
                        }
                        Toggle("Missed yesterday", isOn: $missedYesterday)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .help("A note on habits you didn't tick yesterday, with \"I did it\" to fix the record")
                        Toggle("Month calendars", isOn: $calendarsOn)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .help("Show a calendar button on each habit for its month grid and streak records")
                    }
                    Button {
                        editing = Habit(name: "", symbol: "figure.walk", area: .health, weekdays: Habit.everyDay,
                                        createdAt: Date(), archived: false, completions: [])
                    } label: {
                        Label("New habit", systemImage: "plus")
                    }
                }

                if todayFirst && quickTick && !scheduled.isEmpty {
                    HabitTodayProgressLine(done: doneToday, total: scheduled.count)
                }

                if !active.isEmpty {
                    HStack(spacing: Theme.gap) {
                        StatTile(value: "\(doneToday) of \(scheduled.count)", label: "Today")
                        StatTile(value: "\(best?.0 ?? 0) days", label: "Longest live streak", detail: (best?.0 ?? 0) > 0 ? (best?.1 ?? "") : "")
                        StatTile(value: percent(completion(days: 7)), label: "Last 7 days")
                        StatTile(value: percent(completion(days: 30)), label: "Last 30 days")
                        StatTile(value: "\(record?.0 ?? 0) days", label: "Best streak ever",
                                 detail: (record?.0 ?? 0) > 0 ? (record?.1 ?? "") : "")
                    }
                }

                if active.isEmpty {
                    Surface {
                        EmptyHint(symbol: "repeat", title: "No habits yet",
                                  message: "Add one small thing you want to do most days. One is enough to start.")
                    }
                }

                if todayFirst && !active.isEmpty {
                    let groups = HabitTodayFirst.groups(active, scheduledToday: scheduled, on: today)
                    let nothingLeft = !groups.contains { $0.id == "todo" }
                    ForEach(groups) { group in
                        HabitTodayFirstHeader(group: group, allDone: nothingLeft)
                        ForEach(group.habits) { habit in
                            HabitCard(habit: habit, showQuickTick: quickTick && group.id == "todo") {
                                editing = habit
                            }
                        }
                    }
                } else {
                    ForEach(active) { habit in
                        HabitCard(habit: habit) {
                            editing = habit
                        }
                    }
                }

                if !archived.isEmpty {
                    DisclosureGroup("Archived (\(archived.count))", isExpanded: $showArchived) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(archived) { habit in
                                HStack(spacing: 10) {
                                    Image(systemName: habit.symbol)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 20)
                                    Text(habit.name)
                                    Spacer()
                                    Button("Restore") {
                                        var copy = habit
                                        copy.archived = false
                                        store.saveHabit(copy)
                                    }
                                    Button("Delete", role: .destructive) {
                                        store.deleteHabit(habit.id)
                                    }
                                }
                            }
                        }
                        .padding(.top, 8)
                    }
                }

                // Evening nudge: a Mac notification for habits still to do (off until switched on).
                if !active.isEmpty {
                    HabitNudgePanel()
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1300, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .sheet(item: $editing) { habit in
            HabitEditor(habit: habit, isNew: !store.data.habits.contains { $0.id == habit.id })
        }
    }
}

// MARK: - Card

private struct HabitCard: View {
    @EnvironmentObject var store: AppStore
    var habit: Habit
    // Quick ticks (HabitQuickTick.swift): the big tick button, only on "To do today" cards.
    var showQuickTick: Bool = false
    var onEdit: () -> Void
    // Habit streak calendar (HabitCalendar.swift): which cards have their month grid open.
    @AppStorage(HabitCalendarPrefs.onKey) private var calendarsOn = true
    @AppStorage(HabitCalendarPrefs.openKey) private var openCalendars = ""
    // Missed yesterday (HabitMissedYesterday.swift): the note at the bottom of the card.
    @AppStorage(HabitMissedYesterday.onKey) private var missedYesterday = false

    private var calendarOpen: Bool {
        calendarsOn && HabitCalendarPrefs.isOpen(habit.id, in: openCalendars)
    }

    var body: some View {
        let today = Date()
        let streak = habit.streak(asOf: today)
        let rate = habit.rate(days: 30, asOf: today)
        let bestRun = HabitStreaks.best(habit, asOf: today)?.length ?? 0

        Surface {
          VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 24) {
                if showQuickTick {
                    HabitQuickTickButton(habit: habit)
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        SymbolBadge(symbol: habit.symbol, color: habit.area.color, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(habit.name)
                                .font(.title3.weight(.semibold))
                                .lineLimit(1)
                            HStack(spacing: 8) {
                                Text(habit.scheduleText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                AreaTag(area: habit.area)
                            }
                        }
                        Spacer(minLength: 4)
                        if calendarsOn {
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    openCalendars = HabitCalendarPrefs.toggled(habit.id, in: openCalendars)
                                }
                            } label: {
                                Image(systemName: calendarOpen ? "calendar.circle.fill" : "calendar")
                                    .foregroundStyle(calendarOpen ? habit.area.color : Color.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(calendarOpen ? "Hide the month calendar" : "Month calendar and streak records")
                        }
                        Menu {
                            Button("Edit…", action: onEdit)
                            Button("Archive") {
                                var copy = habit
                                copy.archived = true
                                store.saveHabit(copy)
                            }
                            Divider()
                            Button("Delete", role: .destructive) {
                                store.deleteHabit(habit.id)
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                    WeekDots(habit: habit)
                    HStack(spacing: 14) {
                        HStack(spacing: 4) {
                            Image(systemName: "flame.fill")
                                .foregroundStyle(streak >= 3 ? Theme.ember : Color.secondary)
                            Text(streak == 1 ? "1 day" : "\(streak) days")
                                .font(.stat(13))
                        }
                        Text("\(Int((rate * 100).rounded()))% over 30 days")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        if bestRun > streak {
                            Text("best \(bestRun)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .help("Your longest run so far")
                        }
                    }
                }
                .frame(width: 290, alignment: .leading)

                ViewThatFits(in: .horizontal) {
                    HabitHeatmap(habit: habit, weeks: 52)
                    HabitHeatmap(habit: habit, weeks: 40)
                    HabitHeatmap(habit: habit, weeks: 30)
                    HabitHeatmap(habit: habit, weeks: 20)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if missedYesterday {
                HabitMissedYesterdayNote(habit: habit)
            }
            if calendarOpen {
                Divider()
                HabitMonthCalendar(habit: habit)
                    .transition(.opacity)
            }
          }
        }
        .contextMenu {
            Button("Edit…", action: onEdit)
            Button("Archive") {
                var copy = habit
                copy.archived = true
                store.saveHabit(copy)
            }
            Divider()
            Button("Delete", role: .destructive) {
                store.deleteHabit(habit.id)
            }
        }
    }
}

/// The last seven days as tappable circles, today on the right.
private struct WeekDots: View {
    @EnvironmentObject var store: AppStore
    var habit: Habit

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Day.last(7), id: \.self) { date in
                let done = habit.isDone(on: date)
                let scheduled = habit.isScheduled(on: date)
                let isToday = Day.isSameDay(date, Date())
                Button {
                    store.toggleHabit(habit.id, on: date)
                } label: {
                    VStack(spacing: 3) {
                        Text(date.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2)
                            .foregroundStyle(isToday ? Color.primary : Color.secondary)
                        ZStack {
                            Circle()
                                .fill(done ? habit.area.color : Color.clear)
                            Circle()
                                .strokeBorder(done ? Color.clear : Color.primary.opacity(scheduled ? 0.3 : 0.1),
                                              lineWidth: isToday ? 2 : 1.5)
                            if done {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Color.white)
                            }
                        }
                        .frame(width: 24, height: 24)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(date.formatted(date: .complete, time: .omitted))
            }
        }
    }
}

// MARK: - Heatmap

struct HabitHeatmap: View {
    @EnvironmentObject var store: AppStore
    var habit: Habit
    var weeks: Int

    private let cell: CGFloat = 11
    private let gap: CGFloat = 3

    private struct MonthMark: Identifiable {
        var week: Int
        var label: String
        var id: Int { week }
    }

    private func monthMarks(from firstColumn: Date) -> [MonthMark] {
        var marks: [MonthMark] = []
        var previousMonth = Calendar.current.component(.month, from: firstColumn)
        for week in 1..<max(2, weeks) {
            let date = Day.adding(week * 7, to: firstColumn)
            let month = Calendar.current.component(.month, from: date)
            if month != previousMonth {
                marks.append(MonthMark(week: week, label: date.formatted(.dateTime.month(.abbreviated))))
                previousMonth = month
            }
        }
        return marks
    }

    private func color(for date: Date, today: Date, firstDay: Date) -> Color {
        if date > today { return Color.clear }
        if habit.isDone(on: date) { return habit.area.color }
        if habit.isScheduled(on: date) && date >= firstDay { return Color.primary.opacity(0.11) }
        return Color.primary.opacity(0.045)
    }

    var body: some View {
        let today = Day.start(Date())
        let firstColumn = Day.adding(-7 * (weeks - 1), to: Day.startOfWeek(today))
        let firstDay = Day.start(habit.createdAt)
        let width = CGFloat(weeks) * cell + CGFloat(weeks - 1) * gap

        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                Color.clear
                    .frame(width: width, height: 11)
                ForEach(monthMarks(from: firstColumn)) { mark in
                    Text(mark.label)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .offset(x: CGFloat(mark.week) * (cell + gap))
                }
            }
            HStack(spacing: gap) {
                ForEach(0..<weeks, id: \.self) { week in
                    VStack(spacing: gap) {
                        ForEach(0..<7, id: \.self) { day in
                            let date = Day.adding(week * 7 + day, to: firstColumn)
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(color(for: date, today: today, firstDay: firstDay))
                                .frame(width: cell, height: cell)
                                .onTapGesture {
                                    if date <= today {
                                        store.toggleHabit(habit.id, on: date)
                                    }
                                }
                        }
                    }
                }
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(habit.name), last \(weeks) weeks")
    }
}

// MARK: - Editor

struct HabitEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Habit
    var isNew: Bool

    init(habit: Habit, isNew: Bool) {
        _draft = State(initialValue: habit)
        self.isNew = isNew
    }

    private var weekdayOrder: [Int] {
        let first = Calendar.current.firstWeekday
        return (0..<7).map { (first - 1 + $0) % 7 + 1 }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(isNew ? "New habit" : "Habit") {
                    TextField("Name", text: $draft.name, prompt: Text("Stretch for 10 minutes"))
                    AreaPicker(selection: $draft.area)
                }
                Section("Days") {
                    HStack(spacing: 8) {
                        ForEach(weekdayOrder, id: \.self) { weekday in
                            let isOn = draft.weekdays.contains(weekday)
                            Button {
                                if isOn {
                                    draft.weekdays.remove(weekday)
                                } else {
                                    draft.weekdays.insert(weekday)
                                }
                            } label: {
                                Text(Calendar.current.veryShortWeekdaySymbols[weekday - 1])
                                    .font(.callout.weight(.medium))
                                    .frame(width: 32, height: 32)
                                    .foregroundStyle(isOn ? Color.white : Color.primary)
                                    .background(Circle().fill(isOn ? draft.area.color : Theme.track))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Calendar.current.weekdaySymbols[weekday - 1])
                        }
                    }
                }
                Section("Icon") {
                    SymbolPicker(selection: $draft.symbol, color: draft.area.color)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                if !isNew {
                    Button("Delete habit", role: .destructive) {
                        store.deleteHabit(draft.id)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add habit" : "Save changes") {
                    var result = draft
                    result.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    store.saveHabit(result)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty || draft.weekdays.isEmpty)
            }
            .padding(14)
        }
        .frame(width: 480, height: 520)
    }
}

import SwiftUI

struct TodayView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agenda: CalendarService
    @EnvironmentObject var weather: WeatherService

    @State private var now = Date()
    private let heartbeat = Timer.publish(every: 300, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    TodayHeader()
                    AskJoeyBar()
                    Surface(padding: 16) {
                        DayStrip(
                            events: agenda.events,
                            sessions: store.focusSessions(on: now),
                            sunrise: weather.snapshot?.sunrise,
                            sunset: weather.snapshot?.sunset
                        )
                    }
                    columns(for: geo.size.width)
                        .id(Day.key(now))
                }
                .padding(Theme.pagePadding)
                .frame(maxWidth: 1500, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .pageBackground()
        // Press ? for a card of the keys that work here (Views/Today/TodayKeysCard.swift); off at first.
        .overlay { TodayKeysCardOverlay() }
        .task {
            agenda.refresh()
            await weather.refreshIfNeeded()
            // Photos from this date in past years (On this day); only once Photos is connected.
            await OnThisDay.shared.loadIfNeeded()
            // When to leave for the next event with a place (Leave by); asks Apple Maps only once switched on.
            await LeaveBy.shared.refresh()
        }
        // "Due today": read again on open, every 5 minutes, on coming back, and when tasks change.
        .onAppear {
            WelcomeDue.onToday.reload()
            // "Tomorrow" under it in the evening.
            TodayTomorrow.shared.refresh()
        }
        .onChange(of: store.data.tasks) { _, _ in WelcomeDue.onToday.reload() }
        .onReceive(heartbeat) { _ in
            now = Date()
            agenda.refresh()
            Task { await weather.refreshIfNeeded() }
            Task { await OnThisDay.shared.loadIfNeeded() }
            Task { await LeaveBy.shared.refresh() }
            WelcomeDue.onToday.reload()
            TodayTomorrow.shared.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            now = Date()
            agenda.refresh()
            Task { await weather.refreshIfNeeded() }
            Task { await OnThisDay.shared.loadIfNeeded() }
            Task { await LeaveBy.shared.refresh() }
            WelcomeDue.onToday.reload()
            TodayTomorrow.shared.refresh()
        }
    }

    @ViewBuilder
    private func columns(for width: CGFloat) -> some View {
        if width >= 1120 {
            HStack(alignment: .top, spacing: Theme.gap) {
                VStack(spacing: Theme.gap) {
                    TodayTasksPanel()
                    // Tasks and reminders due today or overdue, with Tomorrow (Views/Today/TodayDue.swift).
                    TodayDuePanel()
                    // Tomorrow's first event and what's due, in the evening (Views/Today/TodayTomorrow.swift).
                    TodayTomorrowRow()
                    TodayMusicPanel()
                    TodayGoalsPanel()
                }
                VStack(spacing: Theme.gap) {
                    TodayLeaveByPanel()
                    AgendaPanel()
                    TodayInboxPanel()
                    TodayFocusPanel()
                    WeekPanel()
                }
                VStack(spacing: Theme.gap) {
                    TodayHabitsPanel()
                    TodayBirthdaysPanel()
                    TodayOnThisDayPanel()
                    // Around New Year, the year's most replayed focus song (Views/Today/TodaySongOfYear.swift).
                    TodaySongOfYearPanel()
                    // Timers Joey set, only while one runs (Services/JoeyTimers.swift).
                    JoeyTimersPanel()
                    TodayClockPanel()
                    // Optional extra panels (Views/Today/TodayExtras.swift; all off at first).
                    TodayExtrasPanels()
                    CheckInPanel()
                    WheelPanel()
                }
            }
        } else if width >= 720 {
            HStack(alignment: .top, spacing: Theme.gap) {
                VStack(spacing: Theme.gap) {
                    TodayTasksPanel()
                    // Tasks and reminders due today or overdue, with Tomorrow (Views/Today/TodayDue.swift).
                    TodayDuePanel()
                    // Tomorrow's first event and what's due, in the evening (Views/Today/TodayTomorrow.swift).
                    TodayTomorrowRow()
                    TodayLeaveByPanel()
                    AgendaPanel()
                    TodayInboxPanel()
                    TodayFocusPanel()
                    TodayGoalsPanel()
                }
                VStack(spacing: Theme.gap) {
                    TodayHabitsPanel()
                    TodayBirthdaysPanel()
                    TodayOnThisDayPanel()
                    // Around New Year, the year's most replayed focus song (Views/Today/TodaySongOfYear.swift).
                    TodaySongOfYearPanel()
                    // Timers Joey set, only while one runs (Services/JoeyTimers.swift).
                    JoeyTimersPanel()
                    TodayClockPanel()
                    // Optional extra panels (Views/Today/TodayExtras.swift; all off at first).
                    TodayExtrasPanels()
                    CheckInPanel()
                    TodayMusicPanel()
                    WeekPanel()
                    WheelPanel()
                }
            }
        } else {
            VStack(spacing: Theme.gap) {
                TodayTasksPanel()
                // Tasks and reminders due today or overdue, with Tomorrow (Views/Today/TodayDue.swift).
                TodayDuePanel()
                // Tomorrow's first event and what's due, in the evening (Views/Today/TodayTomorrow.swift).
                TodayTomorrowRow()
                TodayHabitsPanel()
                TodayBirthdaysPanel()
                TodayOnThisDayPanel()
                // Around New Year, the year's most replayed focus song (Views/Today/TodaySongOfYear.swift).
                TodaySongOfYearPanel()
                // Timers Joey set, only while one runs (Services/JoeyTimers.swift).
                JoeyTimersPanel()
                TodayClockPanel()
                // Optional extra panels (Views/Today/TodayExtras.swift; all off at first).
                TodayExtrasPanels()
                TodayLeaveByPanel()
                AgendaPanel()
                TodayInboxPanel()
                TodayMusicPanel()
                CheckInPanel()
                TodayFocusPanel()
                TodayGoalsPanel()
                WeekPanel()
                WheelPanel()
            }
        }
    }
}

// MARK: - Header

private struct TodayHeader: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agenda: CalendarService

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(alignment: .bottom, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        // A tiny "?" that opens the Keys card with a click (Views/Today/TodayKeysCardButton.swift); off at first.
                        TodayKeysCardButton()
                        // "Week 50" beside the date (Views/Today/TodayExtras.swift; off at first).
                        TodayWeekNumber(date: context.date)
                    }
                    Text(greeting(context.date))
                        .font(.display(38))
                    Text(summary(context.date))
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                WeatherBlock()
            }
        }
    }

    private func greeting(_ date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        let phrase: String
        switch hour {
        case 0..<5: phrase = "Still up"
        case 5..<12: phrase = "Good morning"
        case 12..<18: phrase = "Good afternoon"
        default: phrase = "Good evening"
        }
        let name = store.data.settings.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? phrase : "\(phrase), \(name)"
    }

    /// One sentence on where the day stands.
    private func summary(_ date: Date) -> String {
        var parts: [String] = []

        let habits = store.habits(scheduledOn: date)
        if !habits.isEmpty {
            let done = habits.filter { $0.isDone(on: date) }.count
            if done == habits.count {
                parts.append("All \(habits.count) habits done")
            } else {
                parts.append("\(done) of \(habits.count) habits done")
            }
        }

        let open = store.todayTasks.filter { !$0.isDone }.count
        if open == 0 {
            parts.append(parts.isEmpty ? "Nothing left on today's list" : "nothing left on today's list")
        } else {
            let noun = open == 1 ? "thing" : "things"
            parts.append("\(open) \(noun) left on today's list")
        }

        if let next = agenda.nextEvent(after: date) {
            let time = next.start.formatted(date: .omitted, time: .shortened)
            if next.start <= date {
                parts.append("\(next.title) is on now")
            } else {
                parts.append("next up is \(next.title) at \(time)")
            }
        }

        // Someone's birthday today (from Contacts, unless that's switched off on the Contacts screen).
        let contacts = ContactsStore.shared
        if contacts.showBirthdaysOnToday, contacts.access == .granted {
            let names = contacts.birthdaysToday.map { $0.givenName.isEmpty ? $0.name : $0.givenName }
            if names.count == 1 {
                parts.append("it's \(names[0])'s birthday")
            } else if names.count > 1 {
                parts.append("it's \(names.count) people's birthday")
            }
        }

        guard !parts.isEmpty else { return "A clear day." }
        if parts.count == 1 { return parts[0] + "." }
        let head = parts.dropLast().joined(separator: ", ")
        return "\(head) and \(parts[parts.count - 1])."
    }
}

private struct WeatherBlock: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var weather: WeatherService

    var body: some View {
        if let snapshot = weather.snapshot {
            HStack(alignment: .center, spacing: 18) {
                HStack(spacing: 10) {
                    Image(systemName: WeatherCode.symbol(snapshot.code, isDay: snapshot.isDay))
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 30))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(Int(snapshot.temperature.rounded()))°")
                            .font(.stat(28))
                        Text("\(WeatherCode.text(snapshot.code)) in \(store.data.settings.city)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        if let today = snapshot.today {
                            Text(detail(today))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                HStack(spacing: 12) {
                    ForEach(snapshot.days.dropFirst().prefix(3)) { day in
                        VStack(spacing: 3) {
                            Text(day.date.formatted(.dateTime.weekday(.abbreviated)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Image(systemName: WeatherCode.symbol(day.code))
                                .symbolRenderingMode(.multicolor)
                                .font(.system(size: 15))
                                .frame(height: 18)
                            Text("\(Int(day.high.rounded()))°")
                                .font(.stat(12, weight: .medium))
                        }
                    }
                }
            }
        } else if let problem = weather.problem {
            Text(problem)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 240, alignment: .trailing)
                .multilineTextAlignment(.trailing)
        } else {
            ProgressView()
                .controlSize(.small)
        }
    }

    private func detail(_ today: DayForecast) -> String {
        var text = "High \(Int(today.high.rounded()))°, low \(Int(today.low.rounded()))°"
        if let rain = today.rainChance, rain >= 20 {
            text += ", \(rain)% chance of rain"
        }
        // "Bring a jacket" (Views/Today/TodayFreeTime.swift; switch today.wearHint, off).
        if UserDefaults.standard.bool(forKey: TodayFreeTime.wearKey), let now = weather.snapshot?.temperature {
            text += ". " + TodayFreeTime.wear(now: now, high: today.high, low: today.low, rain: today.rainChance)
        }
        return text
    }
}

// MARK: - Today's list

private struct TodayTasksPanel: View {
    @EnvironmentObject var store: AppStore
    @State private var draft = ""

    var body: some View {
        let tasks = store.todayTasks
        let done = tasks.filter { $0.isDone }.count
        Panel("Today's list") {
            if !tasks.isEmpty {
                Text("\(done) of \(tasks.count)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        } content: {
            VStack(alignment: .leading, spacing: 9) {
                if tasks.isEmpty {
                    Text("Nothing due. Add what matters most today, or star a task to pin it here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(tasks) { task in
                    TaskRow(task: task)
                }
                Divider()
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                    TextField("Add something for today", text: $draft)
                        .textFieldStyle(.plain)
                        .onSubmit {
                            store.addTask(draft, due: Date())
                            draft = ""
                        }
                }
            }
        }
    }
}

// MARK: - Agenda

private struct AgendaPanel: View {
    @EnvironmentObject var agenda: CalendarService

    var body: some View {
        Panel("Agenda") {
            VStack(alignment: .leading, spacing: 10) {
                events
                Divider()
                reminders
            }
        }
    }

    @ViewBuilder
    private var events: some View {
        switch agenda.eventAccess {
        case .notAsked:
            VStack(alignment: .leading, spacing: 8) {
                Text("Show today's events from Calendar here and on the timeline.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Connect Calendar") {
                    Task { await agenda.requestEvents() }
                }
            }
        case .denied:
            VStack(alignment: .leading, spacing: 8) {
                Text("Calendar access is off. Allow full access for Life Dashboard in System Settings, under Privacy & Security, Calendars.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open System Settings") {
                    openPrivacy("Privacy_Calendars")
                }
            }
        case .granted:
            if agenda.events.isEmpty {
                Text("No events today.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(agenda.events) { event in
                        EventRow(event: event)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var reminders: some View {
        switch agenda.reminderAccess {
        case .notAsked:
            Button("Show reminders due today") {
                Task { await agenda.requestReminders() }
            }
            .buttonStyle(.link)
        case .denied:
            Button("Reminders access is off. Open System Settings") {
                openPrivacy("Privacy_Reminders")
            }
            .buttonStyle(.link)
        case .granted:
            if agenda.reminders.isEmpty {
                Text("No reminders due.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(agenda.reminders) { reminder in
                        HStack(spacing: 9) {
                            CheckCircle(isOn: false, color: reminder.color, size: 18) {
                                agenda.complete(reminder)
                            }
                            Text(reminder.title)
                                .lineLimit(2)
                            Spacer(minLength: 6)
                            if let due = reminder.due, Day.start(due) < Day.start(Date()) {
                                Text(Day.relativeLabel(due))
                                    .font(.caption)
                                    .foregroundStyle(Theme.warn)
                            }
                        }
                    }
                }
            }
        }
    }

    private func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct EventRow: View {
    var event: AgendaEvent

    var body: some View {
        let isPast = !event.isAllDay && event.end < Date()
        HStack(alignment: .top, spacing: 10) {
            Text(event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(event.color)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .lineLimit(2)
                if !event.location.isEmpty {
                    Text(event.location)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .opacity(isPast ? 0.5 : 1)
    }
}

// MARK: - Habits

private struct TodayHabitsPanel: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var router: Router

    var body: some View {
        let today = Date()
        let habits = store.habits(scheduledOn: today)
        let done = habits.filter { $0.isDone(on: today) }.count
        Panel("Habits") {
            if !habits.isEmpty {
                HStack(spacing: 6) {
                    Text("\(done) of \(habits.count)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    ProgressRing(progress: Double(done) / Double(habits.count), color: Theme.good, lineWidth: 3)
                        .frame(width: 16, height: 16)
                }
            }
        } content: {
            if habits.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(store.activeHabits.isEmpty ? "No habits yet." : "No habits scheduled today.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Open Habits") { router.pane = .habits }
                        .buttonStyle(.link)
                }
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(habits) { habit in
                        HStack(spacing: 9) {
                            CheckCircle(isOn: habit.isDone(on: today), color: habit.area.color) {
                                store.toggleHabit(habit.id, on: today)
                            }
                            Image(systemName: habit.symbol)
                                .foregroundStyle(habit.area.color)
                                .frame(width: 20)
                            Text(habit.name)
                                .lineLimit(1)
                                .foregroundStyle(habit.isDone(on: today) ? Color.secondary : Color.primary)
                            Spacer(minLength: 6)
                            StreakLabel(count: habit.streak(asOf: today))
                        }
                    }
                }
            }
            // "Fridays are your usual skip day for Gym" (Views/Today/TodayUsualSkipDay.swift, off at first).
            TodayUsualSkipDayLine()
            // Habits missed yesterday, each with "I did it" (Views/Today/TodayMissedYesterday.swift, off at first).
            TodayMissedYesterdayLine()
        }
    }
}

struct StreakLabel: View {
    var count: Int

    var body: some View {
        if count > 0 {
            HStack(spacing: 3) {
                Image(systemName: "flame.fill")
                    .font(.caption)
                Text("\(count)")
                    .font(.stat(12))
            }
            .foregroundStyle(count >= 3 ? Theme.ember : Color.secondary)
            .help("\(count)-day streak")
        }
    }
}

// MARK: - Check-in

private struct CheckInPanel: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var health: HealthBridge

    var body: some View {
        let log = store.logBinding(Date())
        Panel("Check-in") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                if let steps = health.stepsToday {
                    GridRow {
                        Text("Steps").foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Image(systemName: "figure.walk")
                                .foregroundStyle(.secondary)
                            Text(steps.formatted())
                                .font(.stat(15))
                            if health.hasData {
                                Text("from Health")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                GridRow {
                    Text("Mood").foregroundStyle(.secondary)
                    MoodPicker(value: log.mood)
                }
                GridRow {
                    Text("Energy").foregroundStyle(.secondary)
                    LevelPicker(value: log.energy)
                }
                GridRow {
                    Text("Sleep").foregroundStyle(.secondary)
                    SleepControl(hours: log.sleepHours, target: store.data.settings.sleepTarget)
                }
                GridRow {
                    Text("Water").foregroundStyle(.secondary)
                    CountDots(count: log.water, target: store.data.settings.waterTarget,
                              symbol: "drop.fill", color: Color(red: 0.25, green: 0.62, blue: 0.93))
                }
                GridRow {
                    Text("Coffee").foregroundStyle(.secondary)
                    CountDots(count: log.coffee, target: 4,
                              symbol: "cup.and.saucer.fill", color: Color(red: 0.62, green: 0.43, blue: 0.28))
                }
            }
        }
    }
}

struct SleepControl: View {
    @Binding var hours: Double?
    var target: Double

    var body: some View {
        if let value = hours {
            HStack(spacing: 8) {
                Button {
                    hours = max(0, value - 0.5)
                } label: {
                    Image(systemName: "minus")
                }
                Text("\(value.trimmed) h")
                    .font(.stat(15))
                    .frame(minWidth: 46)
                Button {
                    hours = min(16, value + 0.5)
                } label: {
                    Image(systemName: "plus")
                }
                Button {
                    hours = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
            .controlSize(.small)
        } else {
            Button("Log last night") {
                hours = target
            }
            .controlSize(.small)
        }
    }
}

/// A row of tappable icons: tap the nth to set the count to n, tap it again to step back.
struct CountDots: View {
    @Binding var count: Int
    var target: Int
    var symbol: String
    var color: Color

    var body: some View {
        let shown = max(target, min(count + 1, 12))
        HStack(spacing: 4) {
            ForEach(1...max(1, shown), id: \.self) { index in
                Button {
                    count = (count == index) ? index - 1 : index
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 13))
                        .foregroundStyle(index <= count ? color : Color.primary.opacity(0.22))
                        .frame(width: 17, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if count > 12 {
                Text("\(count)")
                    .font(.stat(12))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count)")
    }
}

// MARK: - Focus

private struct TodayFocusPanel: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var timer: FocusTimer
    @EnvironmentObject var router: Router

    var body: some View {
        let minutes = store.focusMinutes(on: Date())
        let sessions = store.focusSessions(on: Date()).count
        Panel("Focus") {
            Button("Open") { router.pane = .focus }
                .buttonStyle(.link)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                ZStack {
                    ProgressRing(progress: timer.progress,
                                 color: timer.phase == .focus ? Theme.accent : Theme.good,
                                 lineWidth: 6)
                    Text(timer.timeText)
                        .font(.stat(17))
                }
                .frame(width: 84, height: 84)

                VStack(alignment: .leading, spacing: 8) {
                    Text(statusLine)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button(primaryTitle) {
                            timer.toggle()
                        }
                        if timer.isActive {
                            Button("Stop") {
                                timer.finishEarly()
                            }
                        }
                    }
                    Text(minutes == 0 ? "No focus time yet today" : "\(minutes) min focused today in \(sessions) \(sessions == 1 ? "block" : "blocks")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            // Daily focus goal: a ring towards today's target (set on the Focus screen; hidden when off).
            if FocusGoal.shared.isOn {
                Divider()
                TodayFocusGoalRow()
            }
            }
        }
    }

    private var primaryTitle: String {
        switch timer.status {
        case .running: return "Pause"
        case .paused: return "Resume"
        case .idle: return timer.phase == .focus ? "Start focus" : "Start break"
        }
    }

    private var statusLine: String {
        switch timer.status {
        case .idle:
            return timer.phase == .focus ? "Ready when you are" : "Time for a break"
        case .running:
            return timer.phase == .focus ? (timer.label.isEmpty ? "Focusing" : timer.label) : "On a break"
        case .paused:
            return "Paused"
        }
    }
}

// MARK: - Goals

private struct TodayGoalsPanel: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var router: Router

    var body: some View {
        let goals = Array(store.activeGoals.sorted { $0.progress > $1.progress }.prefix(5))
        Panel("Goals") {
            Button("All goals") { router.pane = .goals }
                .buttonStyle(.link)
        } content: {
            if goals.isEmpty {
                Text("Pick one thing worth working toward and break it into steps.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 13) {
                    ForEach(goals) { goal in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(goal.title)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text("\(Int((goal.progress * 100).rounded()))%")
                                    .font(.stat(12))
                                    .foregroundStyle(.secondary)
                            }
                            ProgressBar(progress: goal.progress, color: goal.area.color, height: 5)
                            Text(goalDetail(goal))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    private func goalDetail(_ goal: Goal) -> String {
        var parts: [String] = []
        if let next = goal.nextMilestone {
            parts.append("Next: \(next.title)")
        }
        if let days = goal.daysLeft {
            if days < 0 {
                parts.append("\(-days) days over")
            } else if days == 0 {
                parts.append("due today")
            } else {
                parts.append("\(days) days left")
            }
        }
        return parts.isEmpty ? goal.area.title : parts.joined(separator: ", ")
    }
}

// MARK: - Week

private struct WeekPanel: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        let days = Day.last(7)
        Panel("Last 7 days") {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(days, id: \.self) { date in
                    let completion = store.habitCompletion(on: date)
                    let mood = store.log(date).mood
                    let isToday = Day.isSameDay(date, Date())
                    VStack(spacing: 5) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Theme.track)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(isToday ? Theme.accent : Theme.accent.opacity(0.55))
                                .frame(height: max(3, 56 * CGFloat(completion ?? 0)))
                        }
                        .frame(width: 22, height: 56)
                        .help(completion.map { "\(Int(($0 * 100).rounded()))% of habits" } ?? "No habits scheduled")
                        Image(systemName: mood.map { Mood.symbol($0) } ?? "minus")
                            .font(.system(size: 11))
                            .foregroundStyle(mood.map { Mood.color($0) } ?? Color.primary.opacity(0.2))
                            .frame(height: 14)
                        Text(date.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2)
                            .foregroundStyle(isToday ? Color.primary : Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Text("Bars show habits completed, with each day's mood underneath.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Life wheel

private struct WheelPanel: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var router: Router

    var body: some View {
        Panel("Life balance") {
            Button(store.wheelIsRated ? "Update" : "Rate now") { router.pane = .review }
                .buttonStyle(.link)
        } content: {
            if store.wheelIsRated {
                LifeWheel(scores: store.wheelScores)
                    .frame(maxWidth: 300)
                    .frame(maxWidth: .infinity)
            } else {
                Text("Score each part of your life from 1 to 10 to see where it's lopsided.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Joey, mail and music

private struct AskJoeyBar: View {
    @EnvironmentObject var joey: Assistant
    @EnvironmentObject var router: Router
    @State private var text = ""

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(OrbState.idle.color)
                .frame(width: 10, height: 10)
                .shadow(color: OrbState.idle.color.opacity(0.7), radius: 5)
            TextField("Ask Joey, or tell \(JoeyWords.him) what to do", text: $text)
                .textFieldStyle(.plain)
                .font(.title3)
                .onSubmit {
                    let message = text
                    text = ""
                    guard !message.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    router.pane = .joey
                    joey.send(message)
                }
            MicButton(size: 30) { heard in
                router.pane = .joey
                joey.send(heard, speak: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .cardBackground()
    }
}

private struct TodayInboxPanel: View {
    @EnvironmentObject var mail: GmailService
    @EnvironmentObject var router: Router
    @State private var unread: [MailMessage] = []
    @State private var loaded = false

    var body: some View {
        if mail.isConnected {
            Panel("Inbox") {
                Button("Open Mail") { router.pane = .mail }
                    .buttonStyle(.link)
            } content: {
                VStack(alignment: .leading, spacing: 8) {
                    if !loaded {
                        ProgressView()
                            .controlSize(.small)
                    } else if unread.isEmpty {
                        Text("No unread mail.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(unread) { message in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(message.from)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Text(message.subject)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .task {
                unread = (try? await mail.fetch(query: "is:unread in:inbox", limit: 4)) ?? []
                loaded = true
            }
        }
    }
}

private struct TodayMusicPanel: View {
    @EnvironmentObject var spotify: SpotifyService

    var body: some View {
        if spotify.isConnected, let now = spotify.now {
            Panel("Now playing") {
                HStack(spacing: 12) {
                    Artwork(url: now.artworkURL)
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(now.name)
                            .lineLimit(1)
                        Text(now.artist)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    HStack(spacing: 14) {
                        Button {
                            Task { await spotify.previous() }
                        } label: {
                            Image(systemName: "backward.fill")
                        }
                        .help("Previous track")
                        Button {
                            Task { await spotify.toggle() }
                        } label: {
                            Image(systemName: now.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title3)
                        }
                        .help(now.isPlaying ? "Pause" : "Play")
                        Button {
                            Task { await spotify.next() }
                        } label: {
                            Image(systemName: "forward.fill")
                        }
                        .help("Next track")
                    }
                    .buttonStyle(.plain)
                }
            }
            .onAppear { spotify.attach() }
            .onDisappear { spotify.detach() }
        }
    }
}

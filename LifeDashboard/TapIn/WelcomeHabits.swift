import SwiftUI

// MARK: - Today's habits on the welcome screen

/// The "Today's habits" block on the welcome screen: every habit due today as a chip you can
/// tick off right there, with its streak. It uses the same habits as the Habits screen
/// (AppStore.shared), so a tick here counts everywhere. Shows nothing when no habit is due today.
/// Switched on and off (and moved) on the Tap In screen, "Customise the welcome screen".
/// Each chip can also show this week's days as a little row of dots (UserDefaults
/// welcome.habitWeek, on), switched in the same place under "Today's habits".
struct WelcomeHabitsRow: View {
    @EnvironmentObject var store: AppStore
    @AppStorage("welcome.habitWeek") private var showWeek = true
    /// The focus goal's streak under the habits (TapIn/WelcomeFocusStreak.swift).
    @AppStorage("welcome.focusStreak") private var showFocus = true
    @ObservedObject private var focusGoal = FocusGoal.shared
    @ObservedObject private var focusMusic = FocusMusic.shared
    @ObservedObject private var focusTimer = FocusTimer.shared
    @AppStorage(WelcomeFocusMusic.key) private var showMusic = true
    /// "Use your saved Mind songs?" on its own card when the focus row is off
    /// (TapIn/WelcomeAreaMusicHint.swift). Watched so the card follows them.
    @ObservedObject private var musicAreas = FocusMusicAreas.shared
    @ObservedObject private var musicSaved = FocusMusicSaved.shared
    @ObservedObject private var hintMemory = FocusTimerAreaMusicHintMemory.shared
    @ObservedObject private var hintDone = WelcomeAreaMusicHintDone.shared
    @AppStorage(WelcomeAreaMusicHint.key) private var showHint = true
    @AppStorage(FocusTimerAreaMusicHint.skippedKey) private var hintSkipped = ""
    /// "Songs you went back to in your last block" on its own card (TapIn/WelcomeBlockSongs.swift).
    @ObservedObject private var blockPlayed = FocusMusicPlayed.shared
    @ObservedObject private var blockSongsMemory = WelcomeBlockSongsMemory.shared
    @AppStorage(WelcomeBlockSongs.key) private var showBlockSongs = true
    @AppStorage(WelcomeBlockSongs.closedKey) private var blockSongsClosed = ""
    /// "Your song of 2026" around New Year on its own card (TapIn/WelcomeSongOfYear.swift).
    @AppStorage(WelcomeSongOfYear.key) private var showSongOfYear = true
    @AppStorage(WelcomeSongOfYear.anyTimeKey) private var songOfYearAnyTime = false
    @AppStorage(WelcomeSongOfYear.closedKey) private var songOfYearClosed = ""
    /// "Due today": tasks and reminders due today, with a tick and Tomorrow (TapIn/WelcomeDue.swift).
    @ObservedObject private var dueList = WelcomeDue.shared
    @AppStorage(WelcomeDue.key) private var showDue = true
    /// "Tomorrow" under Due today in the evening (TapIn/WelcomeTomorrow.swift).
    @ObservedObject private var tomorrowLine = WelcomeTomorrow.shared
    @ObservedObject private var remindersStore = RemindersStore.shared
    @AppStorage(WelcomeTomorrow.key) private var showTomorrow = true
    /// "Missed yesterday" with "I did it" under the habit chips (TapIn/WelcomeMissedYesterday.swift).
    @AppStorage(WelcomeMissedYesterday.key) private var showMissed = false
    @AppStorage(HabitMissedYesterday.dismissedKey) private var missedClosed = ""
    /// "Fridays are your usual skip day for Gym" under the chips (TapIn/WelcomeUsualSkipDay.swift).
    @AppStorage(WelcomeUsualSkipDay.key) private var showSkipDay = false
    @AppStorage(TodayUsualSkipDay.hiddenKey) private var skipDayHidden = ""
    /// The morning brief shows the same nudge; while it does, this one steps back (TapIn/MorningBriefSkipDay.swift).
    @ObservedObject private var briefSkipDay = MorningBriefSkipDay.shared
    /// Closes the welcome screen (used by "Open Habits").
    let close: () -> Void

    /// The welcome screen can stay up past midnight, but "today" is fixed when it opens,
    /// so a tick never lands on a different day than the one shown.
    @State private var today = Date()

    /// No more than this many chips, so the welcome screen stays tidy.
    private static let limit = 12

    var body: some View {
        let habits = store.habits(scheduledOn: today)
        let focus = showFocus && WelcomeFocusStreakRow.shows(focusGoal)
        // Area goal runs (TapIn/WelcomeAreaGoalRuns.swift), on Sundays by default.
        let areaRuns = !WelcomeAreaGoalRuns.items().isEmpty
        // The block's music on its own card when the focus row isn't there to hold it
        // (TapIn/WelcomeFocusMusic.swift). Reads music and timer so the row follows them.
        let _ = (focusMusic.startedByUs, focusTimer.isActive, focusTimer.phase, showMusic)
        let musicAlone = !focus && WelcomeFocusMusic.shows()
        let _ = (musicAreas.choices.count, musicSaved.songs.count, hintMemory.closed, hintDone.area,
                 focusTimer.area, focusMusic.isOn, musicAreas.isOn, showHint, hintSkipped)
        let hintAlone = !focus && WelcomeAreaMusicHint.shows()
        let _ = (blockPlayed.blocks.count, blockPlayed.recording, blockPlayed.isOn, musicSaved.isOn,
                 blockSongsMemory.touched, showBlockSongs, blockSongsClosed)
        let blockSongs = WelcomeBlockSongs.shows()
        let _ = (showSongOfYear, songOfYearAnyTime, songOfYearClosed)
        let songOfYear = WelcomeSongOfYear.shows()
        let dueRows = showDue && !dueList.items.isEmpty
        let _ = (tomorrowLine.version, remindersStore.pending.count, showTomorrow)
        let tomorrow = tomorrowLine.shows()
        let missedRows = showMissed && !TodayMissedYesterday.missed(store, dismissed: missedClosed, today: today).isEmpty
        if !habits.isEmpty || missedRows || dueRows || tomorrow || focus || areaRuns || musicAlone || hintAlone || blockSongs || songOfYear {
            VStack(alignment: .leading, spacing: 14) {
                if !habits.isEmpty {
                    habitsBlock(habits)
                    // Usual skip day hint (TapIn/WelcomeUsualSkipDay.swift); reads its switch
                    // and hide list above so it follows them.
                    let _ = (showSkipDay, skipDayHidden)
                    if !briefSkipDay.inBrief, WelcomeUsualSkipDay.shows(store, today: today) {
                        WelcomeUsualSkipDayRow(today: today)
                    }
                }
                if missedRows {
                    WelcomeMissedYesterdayRow(today: today)
                }
                if dueRows {
                    WelcomeDueRow(close: close)
                }
                if tomorrow {
                    WelcomeTomorrowRow(close: close)
                }
                if focus {
                    WelcomeFocusStreakRow(close: close)
                }
                if musicAlone {
                    WelcomeFocusMusicRow(onOwnCard: true)
                }
                if hintAlone {
                    WelcomeAreaMusicHintRow(onOwnCard: true)
                }
                if blockSongs {
                    WelcomeBlockSongsRow(close: close)
                }
                if songOfYear {
                    WelcomeSongOfYearRow(close: close)
                }
                if areaRuns {
                    WelcomeAreaGoalRunsRow(close: close)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The heading and the habit chips.
    private func habitsBlock(_ habits: [Habit]) -> some View {
        Group {
            let done = habits.filter { $0.isDone(on: today) }.count
            let shown = Array(habits.prefix(WelcomeHabitsRow.limit))
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text("Today's habits")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text(done == habits.count ? "All done" : "\(done) of \(habits.count) done")
                        .font(.callout.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(done == habits.count ? Theme.good : Color.secondary)
                        .contentTransition(.numericText())
                    if showWeek {
                        let week = WelcomeHabitWeek.total(store.activeHabits, today: today)
                        if week.due > 0 {
                            Text("This week \(week.done) of \(week.due)")
                                .font(.callout)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                                .help("Habit ticks since \(Day.startOfWeek(today).formatted(.dateTime.weekday(.wide))), out of the ones due so far")
                        }
                    }
                    Spacer(minLength: 0)
                    Button {
                        Router.shared.pane = .habits
                        close()
                        TapIn.openMainWindow()
                    } label: {
                        Label("Open Habits", systemImage: Pane.habits.symbol)
                            .font(.callout)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("See every habit, streaks and history")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], alignment: .leading, spacing: 12) {
                    ForEach(shown) { habit in
                        WelcomeHabitChip(habit: habit, day: today, showWeek: showWeek) {
                            withAnimation(.spring(duration: 0.3)) {
                                store.toggleHabit(habit.id, on: today)
                            }
                        }
                    }
                }
                if habits.count > shown.count {
                    Text("And \(habits.count - shown.count) more on the Habits screen.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeOut(duration: 0.2), value: done)
        }
    }
}

/// One habit: its tick, symbol, name and streak. The whole chip is the button.
private struct WelcomeHabitChip: View {
    let habit: Habit
    let day: Date
    /// Show this week's dots under the name.
    var showWeek = false
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        let isDone = habit.isDone(on: day)
        Button(action: toggle) {
            VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                // The same look as CheckCircle, drawn here so the whole chip can be the button.
                ZStack {
                    Circle()
                        .strokeBorder(isDone ? habit.area.color : Color.secondary.opacity(0.55), lineWidth: 1.5)
                    if isDone {
                        Circle().fill(habit.area.color)
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.white)
                    }
                }
                .frame(width: 20, height: 20)
                Image(systemName: habit.symbol)
                    .foregroundStyle(habit.area.color)
                    .frame(width: 18)
                Text(habit.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .strikethrough(isDone, color: .secondary)
                    .foregroundStyle(isDone ? Color.secondary : Color.primary)
                Spacer(minLength: 4)
                StreakLabel(count: habit.streak(asOf: day))
            }
            if showWeek {
                // Lined up under the habit's symbol (tick 20 + gap 10).
                WelcomeHabitWeekDots(habit: habit, today: day)
                    .padding(.leading, 30)
            }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.1 : 0.04))
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .help(helpText(isDone: isDone))
        .accessibilityLabel(isDone ? "\(habit.name), done today. Mark as not done" : "\(habit.name). Mark as done")
    }
}

private extension WelcomeHabitChip {
    func helpText(isDone: Bool) -> String {
        let base = isDone ? "Done today. Click to undo." : "Click to tick off for today"
        guard showWeek else { return base }
        return base + "\n" + WelcomeHabitWeek.sentence(for: habit, today: day)
    }
}

// MARK: - This week as dots

/// How one day of this week went for a habit, for the welcome screen's dots.
enum WelcomeHabitDay {
    case done, missed, due, ahead, rest

    var word: String {
        switch self {
        case .done: return "done"
        case .missed: return "missed"
        case .due: return "still to do"
        case .ahead: return "coming up"
        case .rest: return "rest day"
        }
    }
}

/// This week's days for the welcome screen's habit dots. Uses the same rule as the Habits
/// screen: a day counts when the habit is scheduled and already existed then, or was ticked anyway.
enum WelcomeHabitWeek {
    /// The seven days of the week containing `today` (the Mac's first weekday first).
    static func days(_ today: Date) -> [Date] {
        let start = Day.startOfWeek(today)
        return (0..<7).map { Day.adding($0, to: start) }
    }

    static func state(of habit: Habit, on date: Date, today: Date) -> WelcomeHabitDay {
        if habit.isDone(on: date) { return .done }
        let counts = habit.isScheduled(on: date) && Day.start(date) >= Day.start(habit.createdAt)
        guard counts else { return .rest }
        let delta = Day.daysBetween(today, date)
        if delta < 0 { return .missed }
        return delta == 0 ? .due : .ahead
    }

    /// Ticks so far this week, and how many were due up to and including today.
    static func count(_ habit: Habit, today: Date) -> (done: Int, due: Int) {
        var done = 0
        var due = 0
        for date in days(today) where Day.daysBetween(today, date) <= 0 {
            switch state(of: habit, on: date, today: today) {
            case .done: done += 1; due += 1
            case .missed, .due: due += 1
            default: break
            }
        }
        return (done, due)
    }

    static func total(_ habits: [Habit], today: Date) -> (done: Int, due: Int) {
        habits.reduce((done: 0, due: 0)) { sum, habit in
            let one = count(habit, today: today)
            return (sum.done + one.done, sum.due + one.due)
        }
    }

    /// "This week: 3 of 4 so far. Mon done, Tue missed, …" for the tooltip and VoiceOver.
    static func sentence(for habit: Habit, today: Date) -> String {
        let week = count(habit, today: today)
        let each = days(today).map { date in
            "\(date.formatted(.dateTime.weekday(.abbreviated))) \(state(of: habit, on: date, today: today).word)"
        }
        return "This week: \(week.done) of \(week.due) so far. " + each.joined(separator: ", ")
    }
}

/// A habit's week as seven little dots: filled in the habit's colour when done, a red ring when
/// missed, a ring in the habit's colour for today, a faint ring for days to come and a short dash
/// on rest days. Today has a soft outline so it's easy to find.
struct WelcomeHabitWeekDots: View {
    let habit: Habit
    let today: Date

    var body: some View {
        HStack(spacing: 6) {
            ForEach(WelcomeHabitWeek.days(today), id: \.self) { date in
                dot(WelcomeHabitWeek.state(of: habit, on: date, today: today), isToday: Day.isSameDay(date, today))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WelcomeHabitWeek.sentence(for: habit, today: today))
    }

    @ViewBuilder
    private func dot(_ state: WelcomeHabitDay, isToday: Bool) -> some View {
        ZStack {
            if isToday {
                Circle()
                    .strokeBorder(Color.primary.opacity(0.35), lineWidth: 1)
                    .frame(width: 13, height: 13)
            }
            switch state {
            case .done:
                Circle().fill(habit.area.color)
                    .frame(width: 8, height: 8)
            case .missed:
                Circle().strokeBorder(Theme.warn.opacity(0.75), lineWidth: 1.3)
                    .frame(width: 8, height: 8)
            case .due:
                Circle().strokeBorder(habit.area.color, lineWidth: 1.5)
                    .frame(width: 8, height: 8)
            case .ahead:
                Circle().strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1)
                    .frame(width: 8, height: 8)
            case .rest:
                Capsule().fill(Color.secondary.opacity(0.3))
                    .frame(width: 6, height: 2)
            }
        }
        .frame(width: 13, height: 13)
        .animation(.easeOut(duration: 0.2), value: state)
    }
}

/// The "Today's habits" switch inside "Customise the welcome screen" on the Tap In screen.
struct WelcomeHabitsSettings: View {
    @AppStorage("welcome.habitWeek") private var showWeek = true
    @AppStorage("welcome.focusStreak") private var showFocus = true
    @AppStorage(WelcomeFocusArea.onKey) private var showArea = true
    @AppStorage(FocusQuickButtons.welcomeKey) private var showButtons = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Today's habits")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Toggle(isOn: $showWeek) {
                Label("Show this week as a row of dots on each habit", systemImage: "circle.grid.3x3")
            }
            .help("Filled dots are days you ticked off, red rings are missed days and dashes are rest days. Also adds this week's total next to the heading.")
            // Habits missed yesterday, with "I did it" (TapIn/WelcomeMissedYesterday.swift).
            WelcomeMissedYesterdaySettings()
            // "Fridays are your usual skip day for Gym" under the habits (TapIn/WelcomeUsualSkipDay.swift).
            WelcomeUsualSkipDaySettings()
            // Tasks and reminders due today under the habits (TapIn/WelcomeDue.swift).
            WelcomeDueSettings()
            // Tomorrow's first event and what's due, in the evening (TapIn/WelcomeTomorrow.swift).
            WelcomeTomorrowSettings()
            Toggle(isOn: $showFocus) {
                Label("Show the focus streak and what's left to keep it", systemImage: "flame")
            }
            .help("Your daily focus goal's streak under the habits, with \"45 min to go to keep it\" and a Start focus button. Needs the daily focus goal on (Focus screen).")
            if showFocus {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: $showArea) {
                        Label("Show the area on Start focus and let me change it", systemImage: "tag")
                    }
                    .help("A small menu next to Start focus and the streak saver with the area the block will be filed under (the one from last time), so you can change it before starting.")
                    // Recent block names as chips in the focus row (TapIn/WelcomeRecentNames.swift).
                    WelcomeRecentNamesSettings()
                    Toggle(isOn: $showButtons) {
                        Label("Pause, add time and Stop while a block runs", systemImage: "plus.circle")
                    }
                    .help("While a focus block runs, the focus row shows pause, \"+15\" and Stop buttons. How much + adds is in Settings, General, Focus timer.")
                    StreakSaverSettings()
                }
                .padding(.leading, 22)
            }
            // The block's music with pause and skip (TapIn/WelcomeFocusMusic.swift). Outside the
            // focus streak switch, because it shows on its own card when the focus row is off.
            WelcomeFocusMusicSettings()
            // "Use your saved Mind songs?" (TapIn/WelcomeAreaMusicHint.swift), also outside it.
            WelcomeAreaMusicHintSettings()
            // Songs that played twice in the last block (TapIn/WelcomeBlockSongs.swift).
            WelcomeBlockSongsSettings()
            // The year's most replayed focus song around New Year (TapIn/WelcomeSongOfYear.swift).
            WelcomeSongOfYearSettings()
            WelcomeAreaGoalRunsSettings()
        }
    }
}

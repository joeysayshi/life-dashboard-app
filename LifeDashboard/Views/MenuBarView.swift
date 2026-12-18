import SwiftUI

/// What shows in the menu bar itself: the icon, plus the countdown while a timer runs.
struct MenuBarLabel: View {
    @EnvironmentObject var timer: FocusTimer
    @ObservedObject private var leaving = TapInMenuBar.shared
    @ObservedObject private var goal = FocusGoal.shared

    var body: some View {
        if leaving.leaveAt != nil {
            // A "Leave in…" from the panel is waiting: a lock and the time left.
            HStack(spacing: 4) {
                Image(systemName: "lock.fill")
                Text(leaving.countdown)
                    .monospacedDigit()
            }
        } else if timer.isActive {
            HStack(spacing: 4) {
                Image(systemName: timer.phase == .focus ? "timer" : "cup.and.saucer.fill")
                Text(timer.timeText)
                    .monospacedDigit()
            }
        } else if goal.isOn && goal.menuBarIcon {
            // Daily focus goal ring in place of the sun (switch on the Focus screen),
            // with the streak beside it when that's switched on too.
            HStack(spacing: 3) {
                Image(nsImage: goal.menuBarImage())
                FocusStreakMenuBarCount()
                // Sunday evening target when an area goal run would end tonight (Views/Today/MenuBarAreaGoalDot.swift).
                MenuBarAreaGoalDotView()
                // How many are due today and overdue, when switched on (Views/Today/MenuBarDueCount.swift).
                MenuBarDueCountView()
                MenuBarNextEventView()
                // A dot while new code is waiting to build, when switched on (Services/MenuBarWaitingToBuild.swift).
                MenuBarWaitingToBuildDot()
            }
        } else {
            HStack(spacing: 3) {
                Image(systemName: "sun.horizon.fill")
                FocusStreakMenuBarCount()
                MenuBarAreaGoalDotView()
                MenuBarDueCountView()
                MenuBarNextEventView()
                MenuBarWaitingToBuildDot()
            }
        }
    }
}

/// The panel that drops down from the menu bar: the day at a glance, Joey, music and the timer,
/// without opening the window. In "menu bar only" mode this is the whole app until the window is opened.
struct MenuBarView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agenda: CalendarService
    @EnvironmentObject var timer: FocusTimer
    @EnvironmentObject var weather: WeatherService
    @EnvironmentObject var assistant: Assistant
    @EnvironmentObject var spotify: SpotifyService
    @EnvironmentObject var gmail: GmailService
    @EnvironmentObject var texts: TextLink
    @EnvironmentObject var printer: BambuPrinter
    @EnvironmentObject var router: Router
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    @State private var draft = ""
    @State private var question = ""
    @State private var askedAt: Date? = nil
    /// "+15" and the end time beside the running timer (Views/Today/FocusQuickButtons.swift).
    @AppStorage(FocusQuickButtons.menuBarKey) private var focusButtons = true

    private var timerTitle: String {
        switch timer.status {
        case .running: return "Pause"
        case .paused: return "Resume"
        case .idle: return timer.phase == .focus ? "Start focus" : "Start break"
        }
    }

    /// Joey's answer to the question asked from this panel, once there is one.
    private var answer: String? {
        guard let askedAt else { return nil }
        return store.data.chat.last(where: { $0.role == .joey && $0.date >= askedAt })?.text
    }

    var body: some View {
        let today = Date()
        let habits = store.habits(scheduledOn: today)
        let tasks = store.todayTasks.filter { !$0.isDone }

        VStack(alignment: .leading, spacing: 14) {
            header(today)
            // Area goals first while the Sunday-evening target shows beside the icon
            // (Views/Today/MenuBarAreaGoalUrgent.swift); shows nothing the rest of the time.
            MenuBarAreaGoalRunsRow(atTop: true) {
                router.pane = .focus
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
            TapInMenuBarRow {
                router.pane = .tapIn
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
            joeySection
            if !habits.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    caption("Habits")
                    ForEach(habits) { habit in
                        HStack(spacing: 8) {
                            CheckCircle(isOn: habit.isDone(on: today), color: habit.area.color, size: 18) {
                                store.toggleHabit(habit.id, on: today)
                            }
                            Text(habit.name)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            StreakLabel(count: habit.streak(asOf: today))
                        }
                    }
                }
            }

            // What's due today and overdue, top three with a tick, above Today's list
            // (Views/Today/MenuBarDue.swift; shows nothing when nothing is due).
            MenuBarDueRow { pane in
                router.pane = pane
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
            // From 6 pm, "Tomorrow: 3" and the first names, just under Due today
            // (Views/Today/MenuBarTomorrow.swift; shows nothing earlier or when nothing is due tomorrow).
            MenuBarTomorrowRow { pane in
                router.pane = pane
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }

            VStack(alignment: .leading, spacing: 7) {
                caption("Today's list")
                ForEach(tasks.prefix(5)) { task in
                    HStack(spacing: 8) {
                        CheckCircle(isOn: false, color: task.area?.color ?? Theme.accent, size: 18) {
                            store.toggleTask(task.id)
                        }
                        Text(task.title)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                if tasks.count > 5 {
                    Text("and \(tasks.count - 5) more")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                TextField("Add something for today", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        store.addTask(draft, due: Date())
                        draft = ""
                    }
            }

            // Joey's running timers with +1 min and cancel (Services/JoeyTimersMore.swift; off at first).
            JoeyTimersMenuBarRow()
            // Saved timers as one-click chips (Services/JoeyTimerChipsMenuBar.swift; off at first).
            JoeyTimerChipsMenuBarRow()
            // The next calendar event (Views/Today/MenuBarNextEvent.swift).
            MenuBarNextEventRow()
            // Interval timer, metronome, noise, next alarm and a pinned countdown (Views/ToolboxMore.swift).
            ToolboxMenuBarRows()
            // The stopwatch from ⌘K, while it has time on it (Services/Launcher/LauncherLog.swift).
            StopwatchMenuBarRow()
            // A one-click Breathe break with today's count (Services/Launcher/BreatheMenuBar.swift; off at first).
            BreatheMenuBarRow()

            // While a block plays its own music, this row shows it with pause and skip; otherwise the
            // usual Spotify row (Views/Today/MenuBarFocusMusic.swift).
            MenuBarFocusMusicRow { musicRow }

            printerRow

            HStack(spacing: 10) {
                ProgressRing(progress: timer.progress,
                             color: timer.phase == .focus ? Theme.accent : Theme.good,
                             lineWidth: 3)
                    .frame(width: 22, height: 22)
                Text(timer.timeText)
                    .font(.stat(15))
                if focusButtons, let end = FocusQuickButtons.endText(timer) {
                    Text("ends \(end)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help("When this focus block will end if it carries on now")
                }
                Spacer()
                Button(timerTitle) {
                    // With the name field showing, Start focus reads it like Return does
                    // (length and area from the words; Views/Today/MenuBarFocusName.swift).
                    if timer.status == .idle && timer.phase == .focus && MenuBarFocusName.isOn {
                        MenuBarFocusName.start()
                    } else {
                        timer.toggle()
                    }
                }
                if focusButtons && timer.isActive && timer.phase == .focus {
                    FocusAddTimeButton()
                }
                if timer.isActive {
                    Button("Stop") {
                        timer.finishEarly()
                    }
                    .help(timer.phase == .focus && timer.elapsedMinutes >= 1
                          ? "End the block now and keep the \(timer.elapsedMinutes) min done"
                          : "Stop the timer")
                }
            }

            // "Use your saved Mind songs?" under the running block (Views/Today/MenuBarAreaMusicHint.swift).
            MenuBarAreaMusicHintRow()

            // After a block, its songs that played twice or more with a heart each, while the timer is idle
            // (Views/Today/MenuBarBlockSongs.swift).
            MenuBarBlockSongsRow {
                router.pane = .focus
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }

            // Around New Year, the year's most replayed focus song with play and a heart, while the timer is idle
            // (Views/Today/MenuBarSongOfYear.swift).
            MenuBarSongOfYearRow {
                router.pane = .review
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }

            // Name the next block, with its area guessed, while the timer is idle (Views/Today/MenuBarFocusName.swift).
            MenuBarFocusNameRow()
            // The last few block names as chips, one click to start again (Views/Today/MenuBarRecentNames.swift).
            MenuBarRecentNamesRow()
            // Typing "tonight" there on a Sunday: the runs that end tonight, one click saves one
            // (Views/Today/MenuBarTonightNames.swift).
            MenuBarTonightNamesRow()

            // Daily focus goal (hidden when it's switched off on the Focus screen).
            FocusGoalMenuRow()

            // Area goals still to reach this week, on Sundays (Views/Today/MenuBarAreaGoalRuns.swift).
            MenuBarAreaGoalRunsRow {
                router.pane = .focus
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }

            // New code that hasn't been built and installed yet, with Build Now while home
            // (Services/MenuBarWaitingToBuild.swift; off at first, shows nothing when all is installed).
            MenuBarWaitingToBuildRow {
                UserDefaults.standard.set(SettingsPane.Section.updates.rawValue, forKey: "settingsPane.section")
                router.pane = .settings
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }

            // How many features were added while you were out, with "What's new"
            // (Services/MenuBarNewFeatures.swift; off at first, shows nothing when nothing is new).
            MenuBarNewFeaturesRow()

            statusRow

            Divider()

            HStack {
                Button("Open Life Dashboard") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .help("Settings")
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(16)
        .frame(width: 340)
        .task { await weather.refreshIfNeeded() }
        .onAppear {
            spotify.attach()
            // Reads what's due again each time the panel opens, keeping today's ticks with Undo.
            WelcomeDue.onMenuBar.reload()
            // Looks for code waiting to build again (Services/MenuBarWaitingToBuild.swift).
            MenuBarWaitingToBuild.shared.refresh()
            // Looks for features added since you tapped out (Services/MenuBarNewFeatures.swift).
            MenuBarNewFeatures.shared.refresh()
        }
        .onChange(of: store.data.tasks) { _, _ in WelcomeDue.onMenuBar.reload() }
        .onDisappear { spotify.detach() }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func header(_ today: Date) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(today.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.display(18))
                if let next = agenda.nextEvent(after: today) {
                    Text(next.start <= today
                         ? "\(next.title) is on now"
                         : "Next: \(next.title) at \(next.start.formatted(date: .omitted, time: .shortened))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let now = weather.snapshot {
                HStack(spacing: 5) {
                    Image(systemName: WeatherCode.symbol(now.code, isDay: now.isDay))
                        .symbolRenderingMode(.multicolor)
                    Text("\(Int(now.temperature.rounded()))°")
                        .font(.stat(15))
                }
                .help(now.today.map { "High \(Int($0.high.rounded()))°, low \(Int($0.low.rounded()))°" } ?? "")
            }
        }
    }

    /// Ask Joey something without opening the window. The answer shows here and in the chat.
    private var joeySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            caption("Joey")
            HStack(spacing: 6) {
                TextField("Ask Joey", text: $question)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(ask)
                if assistant.isBusy {
                    Button {
                        assistant.stop()
                    } label: {
                        Image(systemName: "stop.fill")
                    }
                    .help("Stop Joey")
                }
            }
            if let approval = assistant.approval {
                VStack(alignment: .leading, spacing: 6) {
                    Text(approval.message)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Allow") { assistant.resolveApproval(true) }
                            .keyboardShortcut(.defaultAction)
                        Button("Don't allow") { assistant.resolveApproval(false) }
                    }
                }
                .padding(8)
                .background(Theme.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            } else if assistant.isBusy, askedAt != nil {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(assistant.activity.isEmpty ? "Thinking…" : assistant.activity)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else if let answer {
                ScrollView {
                    Text(answer)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func ask() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        askedAt = Date()
        question = ""
        assistant.send(text, speak: false)
    }

    @ViewBuilder
    private var musicRow: some View {
        if spotify.isConnected, let now = spotify.now {
            HStack(spacing: 10) {
                Image(systemName: "music.note")
                    .foregroundStyle(Theme.good)
                VStack(alignment: .leading, spacing: 1) {
                    Text(now.name)
                        .lineLimit(1)
                    Text(now.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    musicButton("backward.fill") { await spotify.previous() }
                    musicButton(now.isPlaying ? "pause.fill" : "play.fill") { await spotify.toggle() }
                    musicButton("forward.fill") { await spotify.next() }
                }
            }
        }
    }

    /// The printer's job at a glance; a click opens the Printer screen.
    @ViewBuilder
    private var printerRow: some View {
        if printer.isSetUp {
            let s = printer.status
            Button {
                router.pane = .printer
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        ProgressRing(progress: s.state.isBusy ? Double(s.percent) / 100 : 0,
                                     color: s.state == .paused ? .yellow : Theme.ember, lineWidth: 3)
                        Image(systemName: "cube.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(s.state.isBusy ? Theme.ember : .secondary)
                    }
                    .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.state.isBusy ? (s.jobName ?? printer.name) : printer.name)
                            .lineLimit(1)
                        Text(printerLine(s))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if s.state.isBusy {
                        Text("\(s.percent)%")
                            .font(.stat(14))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func printerLine(_ s: PrinterStatus) -> String {
        guard printer.link == .online else { return "Not connected" }
        switch s.state {
        case .printing, .preparing, .paused:
            var bits = [s.state.label]
            if let minutes = s.remainingMinutes { bits.append("\(BambuPrinter.duration(minutes)) left") }
            return bits.joined(separator: " · ")
        case .finished where printer.plateNeedsClearing:
            return "Done. Clear the plate."
        default:
            let waiting = printer.queue.filter { $0.status == .waiting }.count
            return waiting > 0 ? "\(s.state.label) · \(waiting) in the queue" : s.state.label
        }
    }

    private func musicButton(_ symbol: String, _ action: @escaping () async -> Bool) -> some View {
        Button {
            Task {
                _ = await action()
                await spotify.refresh()
            }
        } label: {
            Image(systemName: symbol)
                .frame(width: 22, height: 18)
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder
    private var statusRow: some View {
        let unread = gmail.unreadCount ?? 0
        let texting = store.data.settings.texts.isOn
        if unread > 0 || texting {
            HStack(spacing: 14) {
                if unread > 0 {
                    Label("\(unread) unread", systemImage: "envelope")
                }
                if texting {
                    Label(texts.problem == nil ? "Texts on" : "Texts: problem", systemImage: "message")
                        .foregroundStyle(texts.problem == nil ? Color.secondary : Theme.warn)
                        .help(texts.problem ?? texts.status)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

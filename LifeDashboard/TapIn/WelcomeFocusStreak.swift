import SwiftUI

// MARK: - Focus streak on the welcome screen

/// The daily focus goal's live streak, under "Today's habits" on the welcome screen: a ring for
/// today's progress, the streak, and how much focus is left today to keep it going
/// ("45 min to go to keep it"), with a "Start focus" button and an Open Focus link.
/// It uses the same numbers as the Focus screen, Today and the menu bar (FocusGoal.shared and
/// FocusStreak.shared), so they always agree, and it counts the focus block running now.
/// Shows nothing when the daily focus goal is off, or on a day off when there's no streak.
/// Switch: Tap In screen, "Customise the welcome screen", Today's habits
/// (UserDefaults welcome.focusStreak, on). Nothing new is saved or sent anywhere.
struct WelcomeFocusStreakRow: View {
    @ObservedObject private var goal = FocusGoal.shared
    @ObservedObject private var timer = FocusTimer.shared
    @AppStorage(StreakSaver.onKey) private var saverOn = true
    @AppStorage(StreakSaver.fromKey) private var saverFrom = StreakSaver.defaultFrom
    @AppStorage(StreakSaver.shortestKey) private var saverShortest = StreakSaver.defaultShortest
    @AppStorage(WelcomeFocusArea.onKey) private var areaOn = true
    /// Pause, "+15" and Stop beside "Focusing…" (Views/Today/FocusQuickButtons.swift).
    @AppStorage(FocusQuickButtons.welcomeKey) private var focusButtons = true
    /// Closes the welcome screen (used by "Start focus" and "Open Focus").
    let close: () -> Void

    /// True when the row has something to show. The habits block uses this too, so the
    /// welcome screen leaves no gap when neither habits nor the focus goal are due today.
    @MainActor static func shows(_ goal: FocusGoal) -> Bool {
        goal.isOn && (goal.isGoalDay(Date()) || goal.streak > 0)
    }

    var body: some View {
        // Reads goal.tick so the numbers follow the goal's 20-second refresh.
        let _ = goal.tick
        if Self.shows(goal) {
            content
        }
    }

    private var content: some View {
        let streak = goal.streak
        let reached = goal.reachedToday
        let goalDay = goal.isGoalDay(Date())
        let best = FocusStreak.shared.records().best?.length ?? 0
        // Streak saver: in the evening, a streak that would end tonight gets a bigger button
        // that starts a block just long enough to save it.
        let saver = StreakSaver.minutes(on: saverOn, from: saverFrom, shortest: saverShortest,
                                        streak: streak, goalDay: goalDay, reached: reached,
                                        left: goal.leftToday, timerBusy: timer.isActive)
        let line = saver != nil
            ? StreakSaver.line(streak: streak, left: goal.leftToday)
            : Self.line(streak: streak, best: best, goalDay: goalDay, reached: reached,
                        done: goal.todayDone, left: goal.leftToday)
        return VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 14) {
            HStack(spacing: 14) {
                FocusGoalRing(lineWidth: 3.5)
                    .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if streak > 0 {
                            Image(systemName: "flame.fill")
                                .foregroundStyle(streak >= 3 ? Theme.ember : Color.secondary)
                        }
                        Text(streak > 0 ? "Focus streak: \(Self.days(streak))" : "Daily focus goal")
                            .font(.body.weight(.semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    Text(line)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(reached ? Theme.good : (saver != nil ? Theme.ember : Color.secondary))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.numericText())
                }
            }
            .accessibilityElement(children: .combine)
            .help(helpText(streak: streak, best: best, goalDay: goalDay))

            Spacer(minLength: 8)

            // The area the next block will be filed under, changeable before starting.
            if areaOn && !timer.isActive && (saver != nil || (goalDay && !reached)) {
                WelcomeFocusAreaMenu()
            }

            if timer.isActive && timer.phase == .focus {
                Label(focusingText, systemImage: "timer")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(Theme.accent)
                if focusButtons {
                    WelcomeFocusButtons()
                }
            } else if let saver {
                Button {
                    // Keeps a label you've already typed on the timer; otherwise names the block.
                    FocusAreaMemory.shared.keepForBlock()
                    timer.start(minutes: saver, label: timer.label.isEmpty ? "Streak saver" : nil)
                    close()
                } label: {
                    Label("\(saver) min to save it", systemImage: "flame.fill")
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.ember)
                .help("Start a \(saver)-minute focus block now, just enough to reach today's goal and keep your \(Self.days(streak)) streak, and go to your desktop")
            } else if goalDay && !reached && !timer.isActive {
                Button {
                    FocusAreaMemory.shared.keepForBlock()
                    timer.start()
                    close()
                } label: {
                    Label("Start focus", systemImage: "play.fill")
                        .font(.callout)
                }
                .buttonStyle(.bordered)
                .help("Start a focus block now (\(AppStore.shared.data.settings.focusMinutes) min) and go to your desktop")
            }

            Button {
                Router.shared.pane = .focus
                close()
                TapIn.openMainWindow()
            } label: {
                Label("Open Focus", systemImage: Pane.focus.symbol)
                    .font(.callout)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("See the goal, streak records and your focus history")
        }
            // Recent block names as chips, one click to start again (TapIn/WelcomeRecentNames.swift).
            WelcomeRecentNamesRow(close: close)
            // The block's own music with pause and skip (TapIn/WelcomeFocusMusic.swift).
            WelcomeFocusMusicRow()
            // "Use your saved Mind songs?" for the running block (TapIn/WelcomeAreaMusicHint.swift).
            WelcomeAreaMusicHintRow()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: streak)
        .animation(.easeOut(duration: 0.2), value: reached)
    }

    /// "Focusing, 18:20 left", with the block's area when the area menu is on ("Focusing on Mind, …").
    private var focusingText: String {
        if timer.status == .paused { return "Focus paused" }
        if areaOn, let area = timer.area { return "Focusing on \(area.title), \(timer.timeText) left" }
        return "Focusing, \(timer.timeText) left"
    }

    /// "1 day", "5 days".
    static func days(_ count: Int) -> String {
        count == 1 ? "1 day" : "\(count) days"
    }

    /// The line under the streak: what's left today and what it would mean.
    static func line(streak: Int, best: Int, goalDay: Bool, reached: Bool, done: Int, left: Int) -> String {
        if !goalDay {
            return "No goal today, so the streak waits for your next goal day."
        }
        if reached {
            var text = "Goal reached today with \(FocusGoal.text(done))"
            if streak >= 3 && streak >= best {
                text += ", your best run yet"
            }
            return text + "."
        }
        guard streak > 0 else {
            return "\(FocusGoal.text(left)) to go to start a streak."
        }
        var text = "\(FocusGoal.text(left)) to go to keep it"
        if best > 0 && streak + 1 > best {
            text += " and set a new record"
        } else if best == streak + 1 {
            text += " and tie your record"
        }
        return text + "."
    }

    private func helpText(streak: Int, best: Int, goalDay: Bool) -> String {
        var parts = ["Today \(FocusGoal.text(goal.todayDone)) of \(FocusGoal.text(goal.minutes))" + (goalDay ? "" : " (no goal today)")]
        if best > 0 { parts.append("Best ever \(Self.days(best))") }
        parts.append("Counts finished focus blocks and the one running now")
        return parts.joined(separator: ". ") + "."
    }
}

// MARK: - Streak saver

/// Streak saver: on a goal day in the evening (from 7:00 pm by default), when the focus goal
/// isn't reached yet and a streak would end tonight, the welcome screen's focus row swaps
/// "Start focus" for an orange "15 min to save it" button. It starts a focus block just long
/// enough to reach today's goal (what's left, rounded up to 5 minutes, never shorter than the
/// shortest saver block, 15 min by default), so one tap keeps the streak.
/// Mac-only settings in UserDefaults (welcome.streakSaver*); switches are in "Customise the
/// welcome screen", Today's habits. Nothing new is saved or sent anywhere.
enum StreakSaver {
    static let onKey = "welcome.streakSaver"
    static let fromKey = "welcome.streakSaverFrom"
    static let shortestKey = "welcome.streakSaverShortest"
    /// 7:00 pm, in minutes after midnight.
    static let defaultFrom = 19 * 60
    static let defaultShortest = 15
    /// Evening start times to choose from (5 pm to 10 pm).
    static let fromChoices = [17 * 60, 18 * 60, 19 * 60, 20 * 60, 21 * 60, 22 * 60]
    static let shortestChoices = [5, 10, 15, 20, 25]

    /// The saver block's length in minutes, or nil when the saver shouldn't show right now.
    static func minutes(on: Bool, from: Int, shortest: Int, streak: Int, goalDay: Bool,
                        reached: Bool, left: Int, timerBusy: Bool, now: Date = Date()) -> Int? {
        guard on, streak > 0, goalDay, !reached, left > 0, !timerBusy else { return nil }
        let parts = Day.calendar.dateComponents([.hour, .minute], from: now)
        let minuteOfDay = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        guard minuteOfDay >= from else { return nil }
        let roundedUp = ((left + 4) / 5) * 5
        return min(180, max(shortest, roundedUp))
    }

    /// The line under the streak while the saver shows.
    @MainActor static func line(streak: Int, left: Int) -> String {
        "Your \(WelcomeFocusStreakRow.days(streak)) streak ends tonight: \(FocusGoal.text(left)) to go to keep it."
    }

    /// "7:00 pm" style time for the settings menu.
    static func timeText(_ minutes: Int) -> String {
        let date = Day.calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// The streak saver's switch and settings, inside WelcomeHabitsSettings.
struct StreakSaverSettings: View {
    @AppStorage(StreakSaver.onKey) private var on = true
    @AppStorage(StreakSaver.fromKey) private var from = StreakSaver.defaultFrom
    @AppStorage(StreakSaver.shortestKey) private var shortest = StreakSaver.defaultShortest

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $on) {
                Label("Streak saver in the evening", systemImage: "flame.fill")
            }
            .help("When your focus streak would end tonight, the focus row shows an orange \"15 min to save it\" button that starts a block just long enough to reach today's goal.")
            if on {
                HStack(spacing: 12) {
                    Picker("From", selection: $from) {
                        ForEach(StreakSaver.fromChoices, id: \.self) { choice in
                            Text(StreakSaver.timeText(choice)).tag(choice)
                        }
                    }
                    .fixedSize()
                    Picker("Shortest block", selection: $shortest) {
                        ForEach(StreakSaver.shortestChoices, id: \.self) { choice in
                            Text("\(choice) min").tag(choice)
                        }
                    }
                    .fixedSize()
                }
                .padding(.leading, 22)
                .help("The block is what's left of today's goal, rounded up to 5 minutes, and never shorter than this.")
            }
        }
    }
}

// MARK: - Area for the next block

/// The welcome screen's area menu, next to "Start focus" and the streak saver: shows the area the
/// next focus block will be filed under (the timer's area, which FocusAreaMemory remembers from
/// last time) and lets you change it before starting. Picking here is the same as picking on the
/// Focus screen's timer, so it's remembered for next time too. Hidden while a block runs.
/// Switch: Tap In screen, "Customise the welcome screen", Today's habits
/// (UserDefaults welcome.focusArea, on). Nothing new is saved or sent anywhere.
enum WelcomeFocusArea {
    static let onKey = "welcome.focusArea"
}

struct WelcomeFocusAreaMenu: View {
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var memory = FocusAreaMemory.shared

    var body: some View {
        Menu {
            Section("File the next block under") {
                ForEach(LifeArea.allCases) { area in
                    Button {
                        memory.choose(area)
                    } label: {
                        if timer.area == area {
                            Label(area.title, systemImage: "checkmark")
                        } else {
                            Label(area.title, systemImage: area.symbol)
                        }
                    }
                }
                Divider()
                Button {
                    memory.choose(nil)
                } label: {
                    if timer.area == nil {
                        Label("No area", systemImage: "checkmark")
                    } else {
                        Text("No area")
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                if let area = timer.area {
                    Circle()
                        .fill(area.color)
                        .frame(width: 8, height: 8)
                    Text(area.title)
                } else {
                    Image(systemName: "circle.dashed")
                    Text("No area")
                }
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .font(.callout)
            .foregroundStyle(timer.area == nil ? Color.secondary : Color.primary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(helpText)
        .accessibilityLabel("Area for the next focus block: \(timer.area?.title ?? "none")")
        .accessibilityHint("Change it before starting")
    }

    private var helpText: String {
        guard let area = timer.area else {
            return "The next focus block has no area. Pick one so it counts in Focus by area."
        }
        var text = "The next focus block is filed under \(area.title)"
        if let why = memory.sourceText { text += " (\(why))" }
        return text + ". Change it here before starting; it's remembered for next time."
    }
}

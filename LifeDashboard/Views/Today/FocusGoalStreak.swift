import SwiftUI
import AppKit
import Combine
import UserNotifications

/// The notification category for "streak at risk" reminders, so the notification delegate
/// (Views/HabitNudge.swift) shows them while Life Dashboard is in front and opens Focus on a click.
let focusStreakCategory = "focus.streak"

/// Focus goal streak: records for the daily focus goal (best run ever, the live run, this month,
/// your longest runs), the streak beside the menu bar icon, and an evening reminder when a streak
/// would end tonight. Worked out from the focus blocks already logged (the same ones as the Focus
/// screen), using today's goal and goal days, with the same rule as FocusGoal.streak: days without
/// a goal are skipped and an unfinished today doesn't break the run.
/// Mac-only settings in UserDefaults (focusStreak.*); nothing new is synced and nothing goes online.
@MainActor
final class FocusStreak: ObservableObject {
    static let shared = FocusStreak()

    private enum K {
        static let on = "focusStreak.on"
        static let menuBar = "focusStreak.menuBar"
        static let remind = "focusStreak.remind"
        static let minutes = "focusStreak.minutes"
        static let minStreak = "focusStreak.minStreak"
        static let sound = "focusStreak.sound"
        static let handledDay = "focusStreak.handledDay"
        static let last = "focusStreak.last"
    }

    /// Streak lengths the reminder can wait for before it starts coming.
    static let minChoices = [1, 2, 3, 5, 7]

    /// Show the records on the Focus screen.
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on) } }
    /// Show the streak number next to the menu bar icon.
    @Published var menuBar: Bool { didSet { defaults.set(menuBar, forKey: K.menuBar) } }
    /// An evening notification when today's goal isn't reached yet and a streak would end.
    @Published var remind: Bool { didSet { defaults.set(remind, forKey: K.remind); if remind { prepare() } } }
    /// When to remind, in minutes after midnight (19:00 = 1140).
    @Published var minutes: Int { didSet { defaults.set(minutes, forKey: K.minutes) } }
    /// Only remind when the streak is at least this long.
    @Published var minStreak: Int { didSet { defaults.set(minStreak, forKey: K.minStreak) } }
    @Published var sound: Bool { didSet { defaults.set(sound, forKey: K.sound) } }
    /// What happened last time, for the footer.
    @Published private(set) var last: String?

    private let defaults = UserDefaults.standard
    private var timer: Timer?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            K.on: true, K.menuBar: false, K.remind: false, K.minutes: 19 * 60, K.minStreak: 2, K.sound: true,
        ])
        isOn = d.bool(forKey: K.on)
        menuBar = d.bool(forKey: K.menuBar)
        remind = d.bool(forKey: K.remind)
        minutes = max(0, min(24 * 60 - 1, d.integer(forKey: K.minutes)))
        minStreak = max(1, d.integer(forKey: K.minStreak))
        sound = d.bool(forKey: K.sound)
        last = d.string(forKey: K.last)

        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in FocusStreak.shared.check() }
        }
        // Catches up straight after the Mac wakes, if reminder time passed while it slept (same evening only).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(25))
                FocusStreak.shared.check()
            }
        }
    }

    // MARK: Records

    struct Records {
        /// Every run of goal days in a row where the goal was reached, oldest first.
        var runs: [HabitStreakRun] = []
        /// The live streak (same number as everywhere else).
        var live = 0
        /// Goal days reached and goal days due this month, up to today (today only counts once reached).
        var monthMet = 0
        var monthDue = 0
        /// Longest run inside this month.
        var monthBest = 0

        var best: HabitStreakRun? {
            runs.max { a, b in a.length < b.length || (a.length == b.length && a.end > b.end) }
        }
        var top: [HabitStreakRun] {
            Array(runs.sorted { $0.length > $1.length || ($0.length == $1.length && $0.end > $1.end) }
                .filter { $0.length >= 2 }
                .prefix(3))
        }
        /// The run still going, when there is one.
        var liveRun: HabitStreakRun? {
            guard live > 0, let lastRun = runs.last, lastRun.length == live else { return nil }
            return lastRun
        }
    }

    /// Works the records out from every focus block logged (and the one running now), up to five years back.
    func records(now: Date = Date()) -> Records {
        let goal = FocusGoal.shared
        var result = Records()
        result.live = goal.streak
        guard goal.minutes > 0, !goal.days.isEmpty else { return result }

        var byDay: [Date: Int] = [:]
        var first: Date?
        for session in AppStore.shared.data.focus {
            let day = Day.start(session.start)
            byDay[day, default: 0] += session.minutes
            if first == nil || day < first! { first = day }
        }
        let today = Day.start(now)
        byDay[today, default: 0] += FocusTimer.shared.elapsedMinutes
        guard var day = first else { return result }
        day = max(day, Day.adding(-5 * 366, to: today))

        let monthStart = Day.calendar.dateInterval(of: .month, for: today)?.start ?? today
        var current: HabitStreakRun?
        var monthRun = 0
        while day <= today {
            if goal.isGoalDay(day) {
                let met = (byDay[day] ?? 0) >= goal.minutes
                let isToday = day == today
                let inMonth = day >= monthStart
                if met {
                    if var run = current {
                        run.end = day
                        run.length += 1
                        current = run
                    } else {
                        current = HabitStreakRun(start: day, end: day, length: 1)
                    }
                    if inMonth {
                        result.monthMet += 1
                        result.monthDue += 1
                        monthRun += 1
                        result.monthBest = max(result.monthBest, monthRun)
                    }
                } else if !isToday {
                    // A goal day that's over without reaching it ends the run.
                    if let run = current { result.runs.append(run) }
                    current = nil
                    if inMonth {
                        result.monthDue += 1
                        monthRun = 0
                    }
                }
            }
            day = Day.adding(1, to: day)
        }
        if let run = current { result.runs.append(run) }
        return result
    }

    /// One encouraging line, or nil when there's nothing worth saying.
    static func message(live: Int, best: Int, reachedToday: Bool, goalDay: Bool) -> String? {
        guard live > 0 else { return nil }
        if live >= best && live >= 3 { return "You're on your best run yet." }
        let gap = best - live
        if gap > 0 && gap <= 3 {
            let tie = gap == 1 ? "One more goal day ties your record." : "\(gap) more goal days to tie your record."
            return tie
        }
        if goalDay && !reachedToday { return "Reach today's goal to make it \(live + 1)." }
        return nil
    }

    // MARK: Evening reminder

    var remindTimeOfDay: Date {
        get { remindTime(on: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            minutes = (parts.hour ?? 19) * 60 + (parts.minute ?? 0)
        }
    }

    private func remindTime(on day: Date) -> Date? {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }

    /// Once a minute: on a goal day, at reminder time, if the goal isn't reached yet and a long enough streak would end.
    func check(now: Date = Date()) {
        let goal = FocusGoal.shared
        guard remind, goal.isOn else { return }
        let today = Day.key(now)
        guard defaults.string(forKey: K.handledDay) != today else { return }
        guard let time = remindTime(on: now), now >= time else { return }
        defaults.set(today, forKey: K.handledDay)

        let when = now.formatted(.dateTime.weekday(.wide))
        guard goal.isGoalDay(now) else { return }
        if goal.met(on: now) {
            note("No reminder on \(when): the goal was already reached.")
            return
        }
        let streak = goal.streak
        guard streak >= minStreak else {
            note("No reminder on \(when): the streak was \(streak), shorter than \(minStreak).")
            return
        }
        post(streak: streak, now: now, trial: false)
    }

    /// Shows the reminder now, as it would look tonight, for "Try it".
    func tryIt() {
        prepare()
        post(streak: max(1, FocusGoal.shared.streak), now: Date(), trial: true)
    }

    /// The words of a reminder.
    func words(streak: Int, now: Date = Date()) -> (title: String, body: String) {
        let goal = FocusGoal.shared
        let left = max(0, goal.minutes - goal.done(on: now))
        let best = records(now: now).best?.length ?? 0
        let title = streak == 1 ? "Keep your focus streak going" : "Keep your \(streak)-day focus streak"
        var body = "\(FocusGoal.text(left)) of focus to go today to make it \(streak + 1)."
        if best > 0 && streak + 1 > best {
            body += " That would be a new record."
        } else if best > streak + 1 {
            body += " Your record is \(best) days."
        } else if best == streak + 1 {
            body += " That would tie your record."
        }
        return (title, body)
    }

    private func post(streak: Int, now: Date, trial: Bool) {
        let words = words(streak: streak, now: now)
        let content = UNMutableNotificationContent()
        content.title = words.title
        content.body = words.body
        content.categoryIdentifier = focusStreakCategory
        if sound { content.sound = .default }
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
                await MainActor.run { FocusStreak.shared.note("Couldn't show the reminder: notifications for Life Dashboard are turned off in System Settings, Notifications.") }
                return
            }
            try? await center.add(UNNotificationRequest(identifier: "focus.streak", content: content, trigger: nil))
        }
        let time = now.formatted(date: .omitted, time: .shortened)
        note(trial ? "Sent a test reminder at \(time)." : "Last reminder: \(time) on \(now.formatted(.dateTime.weekday(.wide))), \(streak)-day streak.")
    }

    /// Asks for notification permission once the reminder is switched on.
    private func prepare() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    /// A click on the reminder opens the Focus screen.
    func openFocus() {
        Router.shared.pane = .focus
        TapIn.openMainWindow()
    }

    private func note(_ text: String) {
        last = text
        defaults.set(text, forKey: K.last)
    }
}

// MARK: - Menu bar

/// The streak number beside the menu bar icon (switch in the Focus screen's goal panel).
struct FocusStreakMenuBarCount: View {
    @ObservedObject private var goal = FocusGoal.shared
    @ObservedObject private var streak = FocusStreak.shared

    var body: some View {
        // Reads goal.tick so the number follows the 20-second refresh.
        let _ = goal.tick
        if goal.isOn && streak.menuBar && goal.streak > 0 {
            Text("\(goal.streak)")
                .monospacedDigit()
        }
    }
}

// MARK: - Focus screen

/// "Streaks" inside the Focus screen's "Daily focus goal" panel: records, the menu bar switch and the evening reminder.
struct FocusStreakSection: View {
    @ObservedObject private var goal = FocusGoal.shared
    @ObservedObject private var streak = FocusStreak.shared
    @EnvironmentObject var store: AppStore

    var body: some View {
        let _ = goal.tick
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            HStack(spacing: 8) {
                Label("Streaks", systemImage: "flame.fill")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Toggle("Show streak records", isOn: $streak.isOn)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Best run ever, this month and your longest runs")
            }

            if streak.isOn {
                records
            }

            VStack(alignment: .leading, spacing: 10) {
                Toggle("Show the streak next to the menu bar icon", isOn: $streak.menuBar)
                    .help("A small number beside the sun (or the goal ring) in the menu bar, while you have a streak")
                HStack(spacing: 12) {
                    Toggle("Remind me when a streak is at risk", isOn: $streak.remind)
                        .help("One notification on a goal day when the goal isn't reached yet, so the streak doesn't end tonight")
                    Spacer(minLength: 8)
                    Button {
                        streak.tryIt()
                    } label: {
                        Label("Try it", systemImage: "bell")
                    }
                    .controlSize(.small)
                    .help("Show the reminder now, as it would look tonight")
                }
                if streak.remind {
                    HStack(spacing: 12) {
                        DatePicker("At", selection: Binding(get: { streak.remindTimeOfDay }, set: { streak.remindTimeOfDay = $0 }),
                                   displayedComponents: .hourAndMinute)
                            .fixedSize()
                        Picker("Once the streak is", selection: $streak.minStreak) {
                            ForEach(FocusStreak.minChoices, id: \.self) { n in
                                Text(n == 1 ? "1 day" : "\(n) days").tag(n)
                            }
                        }
                        .fixedSize()
                        Toggle("Sound", isOn: $streak.sound)
                    }
                    .padding(.leading, 20)
                }
                if let last = streak.last {
                    Text(last)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .disabled(!goal.isOn)
        .opacity(goal.isOn ? 1 : 0.55)
    }

    @ViewBuilder
    private var records: some View {
        let r = streak.records()
        let best = r.best
        let live = r.live
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                recordTile("Best ever", value: dayCount(best?.length ?? 0),
                           detail: best?.rangeText ?? "Not yet", color: Theme.ember)
                recordTile("Live streak", value: dayCount(live),
                           detail: live == 0 ? "Starts when you reach the goal" : (goal.reachedToday ? "Today counted" : "Going now"),
                           color: .primary)
                recordTile("This month", value: r.monthDue == 0 ? "–" : "\(r.monthMet) of \(r.monthDue)",
                           detail: r.monthDue == 0 ? "No goal days yet"
                               : "\(Int((Double(r.monthMet) / Double(r.monthDue) * 100).rounded()))%, best run \(r.monthBest)",
                           color: .primary)
            }

            if let message = FocusStreak.message(live: live, best: best?.length ?? 0,
                                                 reachedToday: goal.reachedToday, goalDay: goal.isGoalDay(Date())) {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill")
                        .foregroundStyle(Theme.ember)
                    Text(message)
                        .font(.callout)
                }
            }

            let top = r.top
            if !top.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Longest runs")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(Array(top.enumerated()), id: \.offset) { index, run in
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
                            if run == r.liveRun {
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

            Text("Worked out from your logged focus blocks with today's goal (\(FocusGoal.text(goal.minutes))) and goal days.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
        .help("\(label): \(value), \(detail)")
    }

    private func dayCount(_ count: Int) -> String {
        count == 1 ? "1 day" : "\(count) days"
    }
}

import SwiftUI
import AppKit
import Combine
import UserNotifications

/// Focus goal: a daily target for focus time (for example 2 hours), shown as a ring on Today,
/// in the menu bar panel and on the Focus screen, and optionally as a small ring in the menu bar
/// itself. Minutes come from the focus blocks already logged today plus the block running now,
/// so the ring moves while you work. A Mac notification says when you reach it (once a day),
/// and a streak counts the goal days in a row you hit it (days without a goal are skipped).
/// Mac-only settings in UserDefaults (focusGoal.*). Reads the same focus sessions as the Focus
/// screen; nothing new is stored in the synced data and nothing goes online.
@MainActor
final class FocusGoal: ObservableObject {
    static let shared = FocusGoal()

    private enum K {
        static let on = "focusGoal.on"
        static let minutes = "focusGoal.minutes"
        static let days = "focusGoal.days"
        static let notify = "focusGoal.notify"
        static let menuBarIcon = "focusGoal.menuBarIcon"
        static let notifiedDay = "focusGoal.notifiedDay"
    }

    /// Smallest and largest goal, in minutes.
    static let range = 15...600

    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on); refresh() } }
    /// The daily target, in minutes.
    @Published var minutes: Int { didSet { defaults.set(minutes, forKey: K.minutes); refresh() } }
    /// Which days have a goal, as Calendar weekdays (1 = Sunday … 7 = Saturday).
    @Published var days: Set<Int> { didSet { defaults.set(Array(days).sorted(), forKey: K.days); refresh() } }
    /// A Mac notification the first time the goal is reached each day.
    @Published var notify: Bool { didSet { defaults.set(notify, forKey: K.notify) } }
    /// A small goal ring in the menu bar in place of the sun (the timer still shows while it runs).
    @Published var menuBarIcon: Bool { didSet { defaults.set(menuBarIcon, forKey: K.menuBarIcon) } }

    /// Changes every 20 s (and when a block ends or the data changes) so rings follow a running block.
    @Published private(set) var tick = Date()

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var watching = Set<AnyCancellable>()

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            K.on: true, K.minutes: 120, K.days: Array(1...7), K.notify: true, K.menuBarIcon: false,
        ])
        isOn = d.bool(forKey: K.on)
        minutes = min(Self.range.upperBound, max(Self.range.lowerBound, d.integer(forKey: K.minutes)))
        days = Set((d.array(forKey: K.days) as? [Int]) ?? Array(1...7))
        notify = d.bool(forKey: K.notify)
        menuBarIcon = d.bool(forKey: K.menuBarIcon)

        // Already past the goal when the app starts (for example after an update): don't announce it again.
        if isOn, isGoalDay(Date()), done(on: Date()) >= minutes {
            defaults.set(Day.key(), forKey: K.notifiedDay)
        }

        let ticker = Timer(timeInterval: 20, repeats: true) { _ in
            Task { @MainActor in FocusGoal.shared.refresh() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker

        NotificationCenter.default.publisher(for: .focusBlockFinished)
            .sink { _ in Task { @MainActor in FocusGoal.shared.refresh() } }
            .store(in: &watching)
        AppStore.shared.$data
            .map(\.focus.count)
            .removeDuplicates()
            .dropFirst()
            .sink { _ in Task { @MainActor in FocusGoal.shared.refresh() } }
            .store(in: &watching)
    }

    // MARK: Numbers

    func isGoalDay(_ date: Date) -> Bool {
        days.contains(Day.weekday(date))
    }

    /// Focus minutes on a day: logged blocks, plus the block running now when it's today.
    func done(on date: Date) -> Int {
        let logged = AppStore.shared.focusMinutes(on: date)
        let running = Day.isSameDay(date, Date()) ? FocusTimer.shared.elapsedMinutes : 0
        return logged + running
    }

    func progress(on date: Date) -> Double {
        guard minutes > 0 else { return 0 }
        return min(1, Double(done(on: date)) / Double(minutes))
    }

    func met(on date: Date) -> Bool {
        isGoalDay(date) && done(on: date) >= minutes
    }

    var todayDone: Int { done(on: Date()) }
    var todayProgress: Double { progress(on: Date()) }
    var reachedToday: Bool { met(on: Date()) }
    var leftToday: Int { max(0, minutes - todayDone) }

    /// Goal days in a row the goal was reached, counting today only once it's reached.
    var streak: Int {
        guard !days.isEmpty else { return 0 }
        var count = 0
        var day = Day.start()
        if !met(on: day) { day = Day.adding(-1, to: day) }
        for _ in 0..<400 {
            if isGoalDay(day) {
                if met(on: day) { count += 1 } else { break }
            }
            day = Day.adding(-1, to: day)
        }
        return count
    }

    /// The last seven days, oldest first, for the little dots.
    var lastWeek: [Date] { Day.last(7) }

    /// "45 min", "2 h", "1 h 30 min".
    static func text(_ minutes: Int) -> String {
        let m = max(0, minutes)
        if m < 60 { return "\(m) min" }
        let h = m / 60, r = m % 60
        return r == 0 ? "\(h) h" : "\(h) h \(r) min"
    }

    /// One line for where today stands.
    var todayLine: String {
        if !isGoalDay(Date()) {
            return "No goal today" + (todayDone > 0 ? ", \(Self.text(todayDone)) focused" : "")
        }
        if reachedToday {
            let extra = todayDone - minutes
            return "Goal reached" + (extra >= 5 ? ", \(Self.text(extra)) over" : "")
        }
        return "\(Self.text(leftToday)) to go"
    }

    // MARK: Keeping up

    func refresh() {
        tick = Date()
        checkReached()
    }

    private func checkReached() {
        guard isOn, reachedToday else { return }
        let today = Day.key()
        guard defaults.string(forKey: K.notifiedDay) != today else { return }
        defaults.set(today, forKey: K.notifiedDay)
        NSSound(named: NSSound.Name("Hero"))?.play()
        guard notify else { return }
        let streak = self.streak
        // A new record when today's run is longer than every earlier one (Views/Today/FocusGoalStreak.swift).
        let earlierBest = FocusStreak.shared.records().runs.dropLast().map(\.length).max() ?? 0
        let body = streak >= 3 && streak > earlierBest
            ? "\(Self.text(todayDone)) of focus today. That's \(streak) days in a row, your best yet."
            : streak >= 2
            ? "\(Self.text(todayDone)) of focus today. That's \(streak) days in a row."
            : "\(Self.text(todayDone)) of focus today. Nice work."
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = "Focus goal reached"
            content.body = body
            try? await center.add(UNNotificationRequest(identifier: "focus.goal", content: content, trigger: nil))
        }
    }

    // MARK: Menu bar ring

    /// A small ring drawn as a template image, so it takes the menu bar's own colour.
    func menuBarImage() -> NSImage {
        let progress = isGoalDay(Date()) ? todayProgress : 0
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let line: CGFloat = 2.2
            let inset = rect.insetBy(dx: line / 2 + 0.5, dy: line / 2 + 0.5)
            let center = NSPoint(x: inset.midX, y: inset.midY)
            let radius = inset.width / 2

            let track = NSBezierPath(ovalIn: inset)
            track.lineWidth = line
            NSColor.black.withAlphaComponent(0.3).setStroke()
            track.stroke()

            if progress >= 1 {
                NSColor.black.setFill()
                NSBezierPath(ovalIn: inset.insetBy(dx: -line / 2, dy: -line / 2)).fill()
            } else if progress > 0 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: radius, startAngle: 90,
                              endAngle: 90 - 360 * CGFloat(progress), clockwise: true)
                arc.lineWidth = line
                arc.lineCapStyle = .round
                NSColor.black.setStroke()
                arc.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - Ring

/// The goal ring: accent while working towards it, green with a tick once it's reached.
struct FocusGoalRing: View {
    @ObservedObject private var goal = FocusGoal.shared
    var lineWidth: CGFloat = 4
    var showsCentre = true

    var body: some View {
        let reached = goal.reachedToday
        ZStack {
            ProgressRing(progress: goal.isGoalDay(Date()) ? goal.todayProgress : 0,
                         color: reached ? Theme.good : Theme.accent,
                         lineWidth: lineWidth)
            if showsCentre {
                if reached {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.good)
                } else {
                    Image(systemName: "target")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Seven dots for the last week: green when the goal was reached, a faint ring on days without one.
struct FocusGoalWeekDots: View {
    @ObservedObject private var goal = FocusGoal.shared
    var size: CGFloat = 9

    var body: some View {
        HStack(spacing: 4) {
            ForEach(goal.lastWeek, id: \.self) { day in
                let goalDay = goal.isGoalDay(day)
                Group {
                    if !goalDay {
                        Circle().stroke(Theme.track, lineWidth: 1)
                    } else if goal.met(on: day) {
                        Circle().fill(Theme.good)
                    } else if goal.done(on: day) > 0 {
                        Circle().fill(Theme.accent.opacity(0.35 + 0.5 * goal.progress(on: day)))
                    } else {
                        Circle().fill(Theme.track)
                    }
                }
                .frame(width: size, height: size)
                .help(dotHelp(day, goalDay: goalDay))
            }
        }
    }

    private func dotHelp(_ day: Date, goalDay: Bool) -> String {
        let name = day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let done = FocusGoal.text(goal.done(on: day))
        guard goalDay else { return "\(name): \(done), no goal that day" }
        return "\(name): \(done) of \(FocusGoal.text(goal.minutes))" + (goal.met(on: day) ? ", reached" : "")
    }
}

// MARK: - Today

/// The goal line inside Today's Focus panel.
struct TodayFocusGoalRow: View {
    @ObservedObject private var goal = FocusGoal.shared

    var body: some View {
        if goal.isOn {
            HStack(spacing: 12) {
                FocusGoalRing(lineWidth: 4)
                    .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(FocusGoal.text(goal.todayDone)) of \(FocusGoal.text(goal.minutes))")
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                    Text(goal.todayLine)
                        .font(.caption)
                        .foregroundStyle(goal.reachedToday ? Theme.good : Color.secondary)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 4) {
                    StreakLabel(count: goal.streak)
                    FocusGoalWeekDots(size: 7)
                }
            }
            .help("Daily focus goal. Change it on the Focus screen.")
        }
    }
}

// MARK: - Menu bar panel

/// One line under the timer in the menu bar panel.
struct FocusGoalMenuRow: View {
    @ObservedObject private var goal = FocusGoal.shared

    var body: some View {
        if goal.isOn {
            HStack(spacing: 10) {
                FocusGoalRing(lineWidth: 3, showsCentre: false)
                    .frame(width: 22, height: 22)
                Text("Goal \(FocusGoal.text(goal.todayDone)) of \(FocusGoal.text(goal.minutes))")
                    .font(.callout)
                    .monospacedDigit()
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(goal.reachedToday ? "Done" : (goal.isGoalDay(Date()) ? "\(FocusGoal.text(goal.leftToday)) left" : "Day off"))
                    .font(.caption)
                    .foregroundStyle(goal.reachedToday ? Theme.good : Color.secondary)
                StreakLabel(count: goal.streak)
            }
        }
    }
}

// MARK: - Focus screen

/// "Daily focus goal" on the Focus screen: the big ring, the week, and the settings.
struct FocusGoalPanel: View {
    @ObservedObject private var goal = FocusGoal.shared

    private let presets = [60, 90, 120, 180, 240]

    var body: some View {
        Panel("Daily focus goal") {
            Toggle("Daily focus goal", isOn: $goal.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("A daily target for focus time, with a ring on Today and in the menu bar")
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 18) {
                    ZStack {
                        FocusGoalRing(lineWidth: 9, showsCentre: false)
                        VStack(spacing: 0) {
                            Text(goal.isGoalDay(Date()) ? "\(Int((goal.todayProgress * 100).rounded()))%" : "–")
                                .font(.stat(24, weight: .medium))
                            Text("of goal")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 104, height: 104)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(FocusGoal.text(goal.todayDone)) of \(FocusGoal.text(goal.minutes)) today")
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                        Text(goal.todayLine)
                            .font(.callout)
                            .foregroundStyle(goal.reachedToday ? Theme.good : Color.secondary)
                        HStack(spacing: 10) {
                            FocusGoalWeekDots(size: 11)
                            Text(weekSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if goal.streak > 0 {
                            Label("\(goal.streak)-day streak", systemImage: "flame.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(goal.streak >= 3 ? Theme.ember : Color.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .opacity(goal.isOn ? 1 : 0.55)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Stepper(value: $goal.minutes, in: FocusGoal.range, step: 15) {
                            Text("Goal: \(FocusGoal.text(goal.minutes)) a day")
                                .monospacedDigit()
                        }
                        .fixedSize()
                        Spacer(minLength: 8)
                        ForEach(presets, id: \.self) { m in
                            Button(FocusGoal.text(m)) { goal.minutes = m }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(goal.minutes == m ? Theme.accent : nil)
                        }
                    }
                    HStack(spacing: 12) {
                        Text("Goal days")
                        Spacer(minLength: 8)
                        dayPicker
                    }
                    Toggle("Notify me when I reach it", isOn: $goal.notify)
                    Toggle("Show the goal ring in the menu bar (instead of the sun)", isOn: $goal.menuBarIcon)
                }
                .disabled(!goal.isOn)
                .opacity(goal.isOn ? 1 : 0.55)

                // Streak records, the menu bar number and the evening reminder (Views/Today/FocusGoalStreak.swift).
                FocusStreakSection()

                Text("Counts finished focus blocks and the one running now. Days without a goal don't break the streak. Settings stay on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var weekSummary: String {
        let goalDays = goal.lastWeek.filter { goal.isGoalDay($0) && !Day.isSameDay($0, Date()) }
        let met = goalDays.filter { goal.met(on: $0) }.count
        guard !goalDays.isEmpty else { return "Last 7 days" }
        return "Reached \(met) of \(goalDays.count) days before today"
    }

    /// Seven round day buttons, starting on the week's first day.
    private var dayPicker: some View {
        let cal = Calendar.current
        let symbols = cal.veryShortWeekdaySymbols
        let order = (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: 4) {
            ForEach(order, id: \.self) { weekday in
                let on = goal.days.contains(weekday)
                Button {
                    if on { goal.days.remove(weekday) } else { goal.days.insert(weekday) }
                } label: {
                    Text(symbols[weekday - 1])
                        .font(.caption.weight(.semibold))
                        .frame(width: 24, height: 24)
                        .foregroundStyle(on ? Color.white : Color.secondary)
                        .background(Circle().fill(on ? Theme.accent : Color.secondary.opacity(0.15)))
                }
                .buttonStyle(.plain)
                .help("\(cal.weekdaySymbols[weekday - 1])s")
            }
        }
    }
}

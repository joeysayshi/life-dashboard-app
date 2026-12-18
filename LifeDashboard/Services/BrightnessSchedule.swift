import SwiftUI
import AppKit
import Combine

// MARK: - Brightness by time of day

/// Brightness by time of day: the Studio Display gets dimmer by itself in the evening and at night,
/// and brighter again in the morning (like Night Shift, but for brightness).
/// The day has three parts (Day, Evening, Night), each with a start time and a brightness. When a
/// part starts, the display eases to its level over a few minutes, so it never jumps.
/// If you change the brightness yourself (the sliders, the keys or Control Centre), the schedule
/// leaves it alone until the next part of the day starts. It does nothing while Tap In has you away,
/// and catches up when the Mac wakes or you tap back in.
/// Off by default. Mac-only settings in UserDefaults (brightnessSchedule.*); nothing goes online.
/// It sets the brightness through DisplayBrightness, so it changes the same display as the sliders.
@MainActor
final class BrightnessSchedule: ObservableObject {
    static let shared = BrightnessSchedule()

    /// One part of the day.
    struct Period: Identifiable, Equatable {
        let id: Int
        let name: String
        let symbol: String
        /// When it starts, in minutes after midnight.
        var minutes: Int
        /// Its brightness, 0.05 to 1.
        var level: Double
    }

    private enum K {
        static let on = "brightnessSchedule.on"
        static let starts = "brightnessSchedule.starts"
        static let levels = "brightnessSchedule.levels"
        static let fade = "brightnessSchedule.fade"
        static let pausedUntil = "brightnessSchedule.pausedUntil"
        static let last = "brightnessSchedule.last"
        static let held = "brightnessSchedule.held"
        static let onWelcome = "brightnessSchedule.onWelcome"
    }

    /// How long the change from one part of the day to the next takes, in minutes, as offered in the panel.
    static let fadeChoices = [0, 5, 15, 30, 60]

    private static let names = ["Day", "Evening", "Night"]
    private static let symbols = ["sun.max.fill", "sunset.fill", "moon.stars.fill"]
    private static let defaultStarts = [7 * 60, 19 * 60, 22 * 60 + 30]
    private static let defaultLevels = [0.8, 0.45, 0.2]

    @Published var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: K.on)
            if isOn {
                resume(saying: "Switched on at \(Self.time(Date())).")
            } else {
                lastSet = nil
                note("Switched off. The brightness stays where it is.")
            }
        }
    }
    /// Day, Evening and Night, in that order.
    @Published var periods: [Period] {
        didSet {
            save()
            // An edit to the part of the day you're in shows straight away.
            if isOn, pausedUntil == nil { tick() }
        }
    }
    @Published var fadeMinutes: Int { didSet { defaults.set(fadeMinutes, forKey: K.fade) } }
    /// Set when you changed the brightness yourself: the schedule rests until then.
    @Published private(set) var pausedUntil: Date?
    /// What happened last time, for the panel's footer.
    @Published private(set) var last: String?
    /// Set while you've asked for one part of the day's level ("Dim for the evening"): its id.
    @Published private(set) var heldID: Int?
    /// The quick buttons under the brightness slider on the welcome screen.
    @Published var showOnWelcome: Bool { didSet { defaults.set(showOnWelcome, forKey: K.onWelcome) } }

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    /// The level the schedule set last, to notice when someone changes it by hand.
    private var lastSet: Double?
    private var watching: Set<AnyCancellable> = []
    /// The quick ease after "Dim for the evening" or "Back on schedule".
    private var easing: Task<Void, Never>?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [K.on: false, K.fade: 15, K.onWelcome: true])
        let starts = (d.array(forKey: K.starts) as? [Int]).flatMap { $0.count == 3 ? $0 : nil } ?? Self.defaultStarts
        let levels = (d.array(forKey: K.levels) as? [Double]).flatMap { $0.count == 3 ? $0 : nil } ?? Self.defaultLevels
        periods = (0..<3).map { i in
            Period(id: i, name: Self.names[i], symbol: Self.symbols[i],
                   minutes: max(0, min(24 * 60 - 1, starts[i])),
                   level: max(0.05, min(1, levels[i])))
        }
        isOn = d.bool(forKey: K.on)
        fadeMinutes = max(0, d.integer(forKey: K.fade))
        let until = d.double(forKey: K.pausedUntil)
        pausedUntil = until > Date().timeIntervalSince1970 ? Date(timeIntervalSince1970: until) : nil
        last = d.string(forKey: K.last)
        showOnWelcome = d.bool(forKey: K.onWelcome)
        heldID = until > Date().timeIntervalSince1970 ? (d.object(forKey: K.held) as? Int) : nil

        // Every 20 seconds, so a change eases in small steps.
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in
            Task { @MainActor in BrightnessSchedule.shared.tick() }
        }
        // After the Mac or the display wakes, macOS may put back its own level: start fresh, don't call it a hand change.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    BrightnessSchedule.shared.lastSet = nil
                    try? await Task.sleep(for: .seconds(5))
                    BrightnessSchedule.shared.tick()
                }
            }
        }
        // Plugging the display in or out.
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { _ in
                Task { @MainActor in
                    BrightnessSchedule.shared.lastSet = nil
                    try? await Task.sleep(for: .seconds(3))
                    BrightnessSchedule.shared.tick()
                }
            }
            .store(in: &watching)
        // Coming home: catch up a moment after tapping in (Tap In is only read).
        TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .filter { $0 == .home }
            .sink { _ in
                Task { @MainActor in
                    BrightnessSchedule.shared.lastSet = nil
                    try? await Task.sleep(for: .seconds(3))
                    BrightnessSchedule.shared.tick()
                }
            }
            .store(in: &watching)

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            BrightnessSchedule.shared.tick()
        }
    }

    // MARK: The schedule

    /// The parts of the day in the order they come, earliest start first.
    private var sorted: [Period] { periods.sorted { $0.minutes < $1.minutes } }

    private static func minuteOfDay(_ date: Date) -> Double {
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) + Double(parts.second ?? 0) / 60
    }

    /// The part of the day at this minute (before the first start, it's still the last one from last night).
    func period(atMinute m: Double) -> Period {
        let list = sorted
        return list.last { Double($0.minutes) <= m } ?? list[list.count - 1]
    }

    func period(at date: Date = Date()) -> Period { period(atMinute: Self.minuteOfDay(date)) }

    /// The brightness the schedule wants at this minute of the day, easing in after each start.
    func level(atMinute m: Double) -> Double {
        let list = sorted
        let index = list.lastIndex { Double($0.minutes) <= m } ?? (list.count - 1)
        let now = list[index]
        let before = list[(index - 1 + list.count) % list.count]
        var since = m - Double(now.minutes)
        if since < 0 { since += 24 * 60 }
        if fadeMinutes > 0, since < Double(fadeMinutes) {
            let t = since / Double(fadeMinutes)
            // Smooth start and finish, so it's hard to notice.
            let eased = t * t * (3 - 2 * t)
            return before.level + (now.level - before.level) * eased
        }
        return now.level
    }

    func level(at date: Date = Date()) -> Double { level(atMinute: Self.minuteOfDay(date)) }

    /// The next part of the day to start after this moment, and when.
    func next(after date: Date = Date()) -> (period: Period, date: Date) {
        let m = Self.minuteOfDay(date)
        let list = sorted
        let calendar = Calendar.current
        if let upcoming = list.first(where: { Double($0.minutes) > m }),
           let when = calendar.date(bySettingHour: upcoming.minutes / 60, minute: upcoming.minutes % 60, second: 0, of: date) {
            return (upcoming, when)
        }
        let first = list[0]
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) ?? date
        let when = calendar.date(bySettingHour: first.minutes / 60, minute: first.minutes % 60, second: 0, of: tomorrow) ?? tomorrow
        return (first, when)
    }

    // MARK: Running

    /// Sets the display to where the schedule wants it, unless it's off, resting or you're away.
    func tick(now: Date = Date()) {
        guard isOn else { return }
        let display = DisplayBrightness.shared
        guard display.available else { return }
        if TapIn.shared.isOn && TapIn.shared.state == .away { return }
        // A focus block has the display dimmed (Focus quiet): wait until it hands it back.
        if FocusQuiet.shared.holdsDisplay { return }

        if let until = pausedUntil {
            if now < until { return }
            setPaused(nil)
            lastSet = nil
            note("Back on schedule: \(period(at: now).name) at \(Self.time(now)).")
        }

        // Changed by hand since the schedule last set it? Then leave it until the next part of the day.
        display.reread()
        if let lastSet, abs(display.level - lastSet) > 0.03 {
            let upcoming = next(after: now)
            setPaused(upcoming.date)
            setHeld(nil)
            self.lastSet = nil
            note("You changed the brightness yourself at \(Self.time(now)), so the schedule is resting until \(upcoming.period.name) at \(Self.time(upcoming.date)).")
            return
        }

        let target = level(at: now)
        if abs(display.level - target) > 0.004 {
            let first = lastSet == nil
            display.set(target)
            // Only note the first set and the end of a change, not every small step.
            if first || abs(target - period(at: now).level) < 0.004 {
                note("\(period(at: now).name): set to \(Self.percent(target)) at \(Self.time(now)).")
            }
        }
        lastSet = display.level
    }

    /// Called by Focus quiet after it eases the display back at the end of a focus block, so the
    /// level it set isn't taken for a change by hand.
    func forgetLastLevel() {
        lastSet = nil
    }

    /// Puts the display back on schedule now (after resting, or the "Apply now" button).
    func resume(saying text: String? = nil) {
        setPaused(nil)
        lastSet = nil
        if let text { note(text) }
        tick()
    }

    private func setPaused(_ date: Date?) {
        pausedUntil = date
        if let date {
            defaults.set(date.timeIntervalSince1970, forKey: K.pausedUntil)
        } else {
            defaults.removeObject(forKey: K.pausedUntil)
            setHeld(nil)
        }
    }

    private func setHeld(_ id: Int?) {
        heldID = id
        if let id { defaults.set(id, forKey: K.held) } else { defaults.removeObject(forKey: K.held) }
    }

    // MARK: Quick changes ("Dim for the evening", "Back on schedule")

    /// The part of the day you've asked for, while it's being held.
    var held: Period? {
        guard let heldID, let until = pausedUntil, until > Date() else { return nil }
        return periods.first { $0.id == heldID }
    }

    /// When a hold of this part of the day ends: the next time the schedule goes as dim or dimmer,
    /// or the morning (Day), whichever comes first. So "Dim for the evening" at 3 pm lasts until
    /// Night, and "Dim for the night" lasts until the morning.
    func holdEnd(for period: Period, after now: Date = Date()) -> (period: Period, date: Date) {
        var moment = now
        for _ in 0..<4 {
            let upcoming = next(after: moment)
            if upcoming.period.id != period.id,
               upcoming.period.level <= period.level + 0.001 || upcoming.period.id == 0 {
                return upcoming
            }
            moment = upcoming.date.addingTimeInterval(60)
        }
        return next(after: now)
    }

    /// Sets the display to one part of the day's level now, easing over a second or two. With the
    /// schedule on, it holds it there until holdEnd (then the schedule carries on by itself);
    /// with it off, it just sets the level once.
    func hold(_ id: Int, now: Date = Date()) {
        guard let period = periods.first(where: { $0.id == id }) else { return }
        guard DisplayBrightness.shared.available else {
            note("The display's brightness can't be set directly, so \(period.name.lowercased()) brightness couldn't be set.")
            return
        }
        lastSet = nil
        if isOn {
            let end = holdEnd(for: period, after: now)
            setPaused(end.date)
            setHeld(id)
            note("\(period.name) brightness, \(Self.percent(period.level)), from \(Self.time(now)) until \(end.period.name) at \(Self.time(end.date)).")
        } else {
            note("Set to \(period.name.lowercased()) brightness, \(Self.percent(period.level)), at \(Self.time(now)).")
        }
        ease(to: period.level)
    }

    /// Ends a hold or a rest and eases back to where the schedule wants the display now.
    func backOnSchedule(now: Date = Date()) {
        guard isOn else { return }
        setPaused(nil)
        lastSet = nil
        note("Back on schedule at \(Self.time(now)): \(period(at: now).name), \(Self.percent(level(at: now))).")
        ease(to: level(at: now))
    }

    /// A quick, smooth change (about a second), so a button press doesn't make the screen jump.
    private func ease(to target: Double) {
        easing?.cancel()
        let display = DisplayBrightness.shared
        guard display.available else { return }
        display.reread()
        let start = display.level
        easing = Task { @MainActor in
            let steps = 14
            for i in 1...steps {
                if Task.isCancelled { return }
                let t = Double(i) / Double(steps)
                display.set(start + (target - start) * t * t * (3 - 2 * t))
                try? await Task.sleep(for: .milliseconds(70))
            }
        }
    }

    private func save() {
        defaults.set(periods.map(\.minutes), forKey: K.starts)
        defaults.set(periods.map(\.level), forKey: K.levels)
    }

    /// Back to 7:00 am 80%, 7:00 pm 45%, 10:30 pm 20%.
    func restoreDefaults() {
        periods = (0..<3).map { i in
            Period(id: i, name: Self.names[i], symbol: Self.symbols[i], minutes: Self.defaultStarts[i], level: Self.defaultLevels[i])
        }
        fadeMinutes = 15
    }

    private func note(_ text: String) {
        last = text
        defaults.set(text, forKey: K.last)
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    static func percent(_ level: Double) -> String { "\(Int((level * 100).rounded()))%" }

    /// One line for the panel: what's happening now.
    func headline(now: Date = Date()) -> String {
        guard isOn else { return "Off: the brightness stays where you put it" }
        if let period = held, let until = pausedUntil {
            return "Holding \(period.name.lowercased()) brightness, \(Self.percent(period.level)), until \(holdEnd(for: period, after: now).period.name) at \(Self.time(until))\(Calendar.current.isDate(until, inSameDayAs: now) ? "" : " tomorrow")"
        }
        if let until = pausedUntil, until > now {
            return "Resting until \(next(after: now).period.name) at \(Self.time(until)), because you changed it yourself"
        }
        let current = period(at: now)
        let upcoming = next(after: now)
        let today = Calendar.current.isDate(upcoming.date, inSameDayAs: now)
        return "\(current.name) now, \(Self.percent(level(at: now))). \(upcoming.period.name) at \(Self.time(upcoming.date))\(today ? "" : " tomorrow"), \(Self.percent(upcoming.period.level))"
    }
}

// MARK: - Control screen

/// "Brightness by time of day" on the Control screen, under System: the switch, a picture of the
/// day's brightness, and the three parts of the day with their start times and levels.
struct BrightnessSchedulePanel: View {
    @ObservedObject private var schedule = BrightnessSchedule.shared
    @ObservedObject private var display = DisplayBrightness.shared
    @State private var now = Date()
    private let clock = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    var body: some View {
        Panel("Brightness by time of day") {
            Toggle("Brightness by time of day", isOn: $schedule.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("Dim the display by itself in the evening and at night, and brighten it in the morning")
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: schedule.period(at: now).symbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(schedule.headline(now: now))
                            .font(.body.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("\(display.current?.name ?? "The display") eases to each level over a few minutes. Change the brightness yourself and the schedule leaves it alone until the next part of the day.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if schedule.isOn {
                        Button {
                            schedule.resume(saying: "Put back on schedule at \(BrightnessSchedule.time(Date())).")
                            now = Date()
                        } label: {
                            Label(schedule.pausedUntil == nil ? "Apply now" : "Resume", systemImage: "arrow.clockwise")
                        }
                        .help("Set the brightness to where the schedule wants it right now")
                    }
                }

                if !display.available {
                    Label("This display's brightness can't be set directly, so the schedule can't change it.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(Theme.warn)
                }

                BrightnessDayStrip(schedule: schedule, now: now)
                    .opacity(schedule.isOn ? 1 : 0.55)

                VStack(spacing: 6) {
                    ForEach($schedule.periods) { $period in
                        periodRow($period)
                    }
                }
                .disabled(!schedule.isOn)
                .opacity(schedule.isOn ? 1 : 0.55)

                HStack(spacing: 12) {
                    Picker("Change over", selection: $schedule.fadeMinutes) {
                        ForEach(BrightnessSchedule.fadeChoices, id: \.self) { m in
                            Text(m == 0 ? "At once" : "\(m) min").tag(m)
                        }
                    }
                    .fixedSize()
                    .help("How long the display takes to reach each new level")
                    Spacer()
                    Button("Restore defaults") { schedule.restoreDefaults() }
                        .controlSize(.small)
                }
                .disabled(!schedule.isOn)
                .opacity(schedule.isOn ? 1 : 0.55)

                // Warmer colours too: Night Shift on the same timetable (NightWarmth.swift).
                NightWarmthSection(now: now)

                Toggle(isOn: $schedule.showOnWelcome) {
                    Label("Quick buttons on the welcome screen: \"Dim for the evening\", \"Back on schedule\"", systemImage: "hand.wave")
                }
                .disabled(!schedule.isOn)
                .help("Under the brightness slider when you tap in. The same commands are in ⌘K: type \"dim\" or \"brightness\".")

                Text(schedule.last ?? "Does nothing while Tap In has you away, and catches up when the Mac wakes or you tap back in. Settings stay on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onReceive(clock) { now = $0 }
    }

    private func periodRow(_ period: Binding<BrightnessSchedule.Period>) -> some View {
        let isNow = schedule.isOn && schedule.period(at: now).id == period.wrappedValue.id
        return HStack(spacing: 12) {
            Image(systemName: period.wrappedValue.symbol)
                .foregroundStyle(isNow ? Theme.accent : Color.secondary)
                .frame(width: 22)
            Text(period.wrappedValue.name)
                .font(.body.weight(isNow ? .semibold : .regular))
                .frame(width: 70, alignment: .leading)
            DatePicker("\(period.wrappedValue.name) starts", selection: Binding(get: {
                Calendar.current.date(bySettingHour: period.wrappedValue.minutes / 60, minute: period.wrappedValue.minutes % 60, second: 0, of: Date()) ?? Date()
            }, set: { new in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: new)
                period.wrappedValue.minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .fixedSize()
            Image(systemName: "sun.min.fill")
                .foregroundStyle(.secondary)
            Slider(value: period.level, in: 0.05...1)
                .frame(maxWidth: 260)
                .accessibilityLabel("\(period.wrappedValue.name) brightness")
                .accessibilityValue(BrightnessSchedule.percent(period.wrappedValue.level))
            Image(systemName: "sun.max.fill")
                .foregroundStyle(.secondary)
            Text(BrightnessSchedule.percent(period.wrappedValue.level))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
            Spacer(minLength: 0)
            if isNow {
                Text("NOW")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(isNow ? Theme.accent.opacity(0.10) : Color.clear))
    }
}

/// A picture of the day: the brightness from midnight to midnight, with a line at the time now.
struct BrightnessDayStrip: View {
    @ObservedObject var schedule: BrightnessSchedule
    var now: Date
    @ObservedObject var warmth = NightWarmth.shared

    var body: some View {
        // Worked out here, so the drawing only uses plain numbers.
        let steps = 288
        let levels = (0...steps).map { schedule.level(atMinute: min(Double($0) * 1440 / Double(steps), 1439.9)) }
        let starts = schedule.periods.map(\.minutes)
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let nowMinute = Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        let nowLevel = schedule.level(atMinute: nowMinute)
        let accent = Theme.accent
        let ember = Theme.ember
        // The warmth (Night Shift) through the day, as a dashed orange line, when that's on too.
        let warmLevels: [Double]? = warmth.running
            ? (0...steps).map { warmth.warmth(atMinute: min(Double($0) * 1440 / Double(steps), 1439.9)) }
            : nil
        return VStack(spacing: 4) {
            Canvas { context, size in
                let w = size.width, h = size.height
                func y(_ level: Double) -> CGFloat { h - CGFloat(level) * (h - 4) }
                var line = Path()
                var area = Path()
                area.move(to: CGPoint(x: 0, y: h))
                for i in 0...steps {
                    let point = CGPoint(x: w * CGFloat(i) / CGFloat(steps), y: y(levels[i]))
                    if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
                    area.addLine(to: point)
                }
                area.addLine(to: CGPoint(x: w, y: h))
                area.closeSubpath()
                context.fill(area, with: .linearGradient(Gradient(colors: [accent.opacity(0.35), accent.opacity(0.05)]),
                                                         startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h)))
                context.stroke(line, with: .color(accent), lineWidth: 2)

                if let warmLevels {
                    var warm = Path()
                    for i in 0...steps {
                        let point = CGPoint(x: w * CGFloat(i) / CGFloat(steps), y: y(warmLevels[i]))
                        if i == 0 { warm.move(to: point) } else { warm.addLine(to: point) }
                    }
                    context.stroke(warm, with: .color(ember.opacity(0.8)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }

                // Where each part of the day starts.
                for start in starts {
                    let x = w * CGFloat(start) / 1440
                    var tick = Path()
                    tick.move(to: CGPoint(x: x, y: 0))
                    tick.addLine(to: CGPoint(x: x, y: h))
                    context.stroke(tick, with: .color(Color.secondary.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }

                // Now.
                let x = w * CGFloat(nowMinute / 1440)
                var mark = Path()
                mark.move(to: CGPoint(x: x, y: 0))
                mark.addLine(to: CGPoint(x: x, y: h))
                context.stroke(mark, with: .color(ember), lineWidth: 2)
                let dot = CGPoint(x: x, y: y(nowLevel))
                context.fill(Path(ellipseIn: CGRect(x: dot.x - 4, y: dot.y - 4, width: 8, height: 8)), with: .color(ember))
            }
            .frame(height: 64)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement()
            .accessibilityLabel("Brightness through the day")
            .accessibilityValue(schedule.headline(now: now))

            HStack {
                Text("12 am")
                Spacer()
                Text("6 am")
                Spacer()
                Text("12 pm")
                Spacer()
                Text("6 pm")
                Spacer()
                Text("12 am")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }
}

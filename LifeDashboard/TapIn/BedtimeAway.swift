import SwiftUI
import AppKit
import Combine
import UserNotifications

/// Away at bedtime: Tap In goes into Away mode by itself at the bedtime you choose, so the Mac
/// is locked and the desk watched overnight even if you forget the tag. It uses the menu bar's
/// "Leave in…" countdown (so you can cancel it from the menu bar), and by default it waits until
/// you've stopped using the Mac. In the morning you come back in the usual way (tag, password…)
/// and the first tap of the day shows the morning brief.
/// It can only ever lock (the same TapIn.leave() as the tag); it never unlocks anything.
/// Mac-only settings in UserDefaults (bedtime.*), off until switched on. Nothing goes online.
@MainActor
final class BedtimeAway: ObservableObject {
    static let shared = BedtimeAway()

    private enum K {
        static let on = "bedtime.on"
        static let minutes = "bedtime.minutes"
        static let days = "bedtime.days"
        static let warn = "bedtime.warn"
        static let idleOnly = "bedtime.idleOnly"
        static let idleMinutes = "bedtime.idleMinutes"
        static let handled = "bedtime.handled"
        static let skipped = "bedtime.skipped"
    }

    /// How long after bedtime it keeps trying (for example while you're still at the Mac).
    static let window: TimeInterval = 4 * 3600

    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on); if !isOn { stopOwnCountdown() }; check() } }
    /// Bedtime, in minutes after midnight (23:30 = 1410).
    @Published var minutes: Int { didSet { defaults.set(minutes, forKey: K.minutes) } }
    /// Which nights, as Calendar weekdays (1 = Sunday … 7 = Saturday) of the evening it starts.
    @Published var days: Set<Int> { didSet { defaults.set(Array(days).sorted(), forKey: K.days) } }
    /// Minutes of countdown (with a notification) before the lock goes up; 0 = no countdown.
    @Published var warn: Int { didSet { defaults.set(warn, forKey: K.warn) } }
    /// Waits until the Mac hasn't been touched for `idleMinutes`.
    @Published var idleOnly: Bool { didSet { defaults.set(idleOnly, forKey: K.idleOnly) } }
    @Published var idleMinutes: Int { didSet { defaults.set(idleMinutes, forKey: K.idleMinutes) } }

    /// What it's doing or did last, in a few words.
    @Published private(set) var status: String? = nil

    /// The bedtime already dealt with (locked, counting down or cancelled), and one you skipped.
    private var handled: Date? { didSet { save(handled, K.handled) } }
    private var skipped: Date? { didSet { save(skipped, K.skipped) } }
    /// While our own countdown runs (and a little after), a leave counts as a bedtime leave.
    private var ownLeaveUntil: Date? = nil

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var watching = Set<AnyCancellable>()

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            K.on: false, K.minutes: 23 * 60 + 30, K.days: Array(1...7), K.warn: 5,
            K.idleOnly: true, K.idleMinutes: 5,
        ])
        isOn = d.bool(forKey: K.on)
        minutes = max(0, min(24 * 60 - 1, d.integer(forKey: K.minutes)))
        days = Set((d.array(forKey: K.days) as? [Int]) ?? Array(1...7))
        warn = max(0, min(15, d.integer(forKey: K.warn)))
        idleOnly = d.bool(forKey: K.idleOnly)
        idleMinutes = max(1, min(60, d.integer(forKey: K.idleMinutes)))
        let h = d.double(forKey: K.handled), s = d.double(forKey: K.skipped)
        handled = h > 0 ? Date(timeIntervalSince1970: h) : nil
        skipped = s > 0 ? Date(timeIntervalSince1970: s) : nil

        // A countdown cancelled from the menu bar (still home a moment later) means "not tonight".
        TapInMenuBar.shared.$leaveAt
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] leaveAt in
                guard leaveAt == nil else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    self?.countdownEnded()
                }
            }
            .store(in: &watching)
        // Read-only: notes when the bedtime lock actually went up.
        TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] state in
                Task { @MainActor in self?.stateChanged(state) }
            }
            .store(in: &watching)

        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    // MARK: When

    /// Bedtime on the evening of `day`.
    private func bedtime(on day: Date) -> Date? {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }

    private func counts(_ start: Date) -> Bool {
        days.contains(Calendar.current.component(.weekday, from: start))
    }

    /// Tonight's bedtime if we're between it and four hours later (so 12:30 am still belongs to last night).
    func currentNight(now: Date = Date()) -> Date? {
        let cal = Calendar.current
        for back in 0...1 {
            guard let day = cal.date(byAdding: .day, value: -back, to: now),
                  let start = bedtime(on: day) else { continue }
            if start <= now, now < start.addingTimeInterval(Self.window), counts(start) { return start }
        }
        return nil
    }

    /// The next bedtime that will lock the Mac (tonight's if it's still to come or going on now).
    func nextBedtime(now: Date = Date()) -> Date? {
        if let night = currentNight(now: now), night != handled, night != skipped { return night }
        let cal = Calendar.current
        for ahead in 0...7 {
            guard let day = cal.date(byAdding: .day, value: ahead, to: now),
                  let start = bedtime(on: day) else { continue }
            if start > now, counts(start), start != skipped { return start }
        }
        return nil
    }

    /// "11:30 pm tonight", "11:30 pm tomorrow", "11:30 pm Friday".
    static func describe(_ date: Date, now: Date = Date()) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let cal = Calendar.current
        if date <= now { return "\(time) tonight (now)" }
        let evening = cal.date(byAdding: .hour, value: -4, to: date) ?? date
        if cal.isDate(evening, inSameDayAs: now) { return "\(time) tonight" }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(evening, inSameDayAs: tomorrow) {
            return "\(time) tomorrow"
        }
        return "\(time) \(date.formatted(.dateTime.weekday(.wide)))"
    }

    var bedtimeTime: Date {
        get { bedtime(on: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            minutes = (parts.hour ?? 23) * 60 + (parts.minute ?? 30)
        }
    }

    // MARK: Checking

    /// Runs every 30 s: at bedtime (and once you've stopped using the Mac), starts the countdown or locks.
    func check() {
        guard isOn else { status = nil; return }
        let tapIn = TapIn.shared
        guard tapIn.isOn else { status = "Tap In is off, so nothing will lock."; return }
        guard tapIn.state == .home else { return }
        guard let night = currentNight() else { return }
        if night == skipped || night == handled { return }
        // Someone already started a "Leave in…" from the menu bar: leave that one alone.
        if TapInMenuBar.shared.leaveAt != nil { return }
        if idleOnly {
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            if idle < Double(idleMinutes * 60) {
                status = "It's bedtime: waiting until you've left the Mac alone for \(idleMinutes) min."
                return
            }
        }
        handled = night
        if warn > 0 {
            ownLeaveUntil = Date().addingTimeInterval(Double(warn * 60) + 30)
            TapInMenuBar.shared.leave(inMinutes: warn)
            status = "Bedtime: locking at \(Date().addingTimeInterval(Double(warn * 60)).formatted(date: .omitted, time: .shortened)). Cancel it from the menu bar."
            notify(title: "Away at bedtime in \(warn) min",
                   body: "The Mac locks and Tap In watches the desk. Cancel it from Life Dashboard in the menu bar.")
        } else {
            ownLeaveUntil = Date().addingTimeInterval(30)
            TapInMenuBar.shared.leaveNow()
        }
    }

    /// Locks right now, as if bedtime had come.
    func lockNow() {
        if let night = currentNight() { handled = night }
        ownLeaveUntil = Date().addingTimeInterval(30)
        TapInMenuBar.shared.leaveNow()
    }

    /// "Hey Joey, goodnight" (TapIn/BedtimeGoodnight.swift, off at first): starts tonight's bedtime
    /// countdown straight away instead of waiting for the Mac to go idle. `early` lets it count as
    /// bedtime up to that many minutes before. Returns the minutes counted down, or nil when it isn't
    /// bedtime, tonight is skipped or already done, or a "Leave in…" is already running. The countdown
    /// is at least 1 min so it can still be cancelled from the menu bar. Like the rest, it only locks.
    func startFromGoodnight(early: Int, now: Date = Date()) -> Int? {
        guard isOn, TapIn.shared.isOn, TapIn.shared.state == .home else { return nil }
        guard TapInMenuBar.shared.leaveAt == nil else { return nil }
        guard let night = currentNight(now: now) ?? comingNight(within: early, now: now),
              night != skipped, night != handled else { return nil }
        handled = night
        let minutes = max(1, warn)
        ownLeaveUntil = now.addingTimeInterval(Double(minutes * 60) + 30)
        TapInMenuBar.shared.leave(inMinutes: minutes)
        status = "Goodnight: locking at \(now.addingTimeInterval(Double(minutes * 60)).formatted(date: .omitted, time: .shortened)). Cancel it from the menu bar."
        return minutes
    }

    /// A bedtime still to come within `early` minutes (for "goodnight" said a little before bedtime).
    private func comingNight(within early: Int, now: Date) -> Date? {
        guard early > 0 else { return nil }
        let cal = Calendar.current
        for ahead in 0...1 {
            guard let day = cal.date(byAdding: .day, value: ahead, to: now),
                  let start = bedtime(on: day) else { continue }
            if start > now, start.timeIntervalSince(now) <= Double(early * 60), counts(start) { return start }
        }
        return nil
    }

    /// Skips the next bedtime (tonight's, or the next one if tonight's has passed).
    func skipNext() {
        // While tonight's countdown runs, "skip" means tonight; otherwise the next bedtime to come.
        let counting = isBedtimeLeave && TapInMenuBar.shared.leaveAt != nil
        guard let next = counting ? currentNight() : nextBedtime() else { return }
        skipped = next
        stopOwnCountdown()
        status = "Skipping \(Self.describe(next))."
    }

    func undoSkip() {
        skipped = nil
        status = nil
        check()
    }

    var nextIsSkipped: Bool {
        guard let skipped else { return false }
        return skipped.addingTimeInterval(Self.window) > Date()
    }

    /// True for a few moments after our own bedtime lock, so the Leaving checklist can stay out of it.
    var isBedtimeLeave: Bool {
        guard let ownLeaveUntil else { return false }
        return Date() <= ownLeaveUntil
    }

    private func stopOwnCountdown() {
        guard isBedtimeLeave, TapInMenuBar.shared.leaveAt != nil else { return }
        ownLeaveUntil = nil
        TapInMenuBar.shared.cancelLeave()
    }

    private func countdownEnded() {
        guard ownLeaveUntil != nil else { return }
        // Still home after the countdown went away: it was cancelled. Tonight stays handled.
        if TapIn.shared.state == .home {
            ownLeaveUntil = nil
            status = "You stopped tonight's bedtime lock. It'll try again \(nextBedtime().map { Self.describe($0) } ?? "next time")."
        }
    }

    private func stateChanged(_ state: TapIn.State) {
        if state == .away, isBedtimeLeave {
            status = "Locked for the night at \(Date().formatted(date: .omitted, time: .shortened))."
        }
        if state == .home { ownLeaveUntil = nil }
    }

    private func save(_ date: Date?, _ key: String) {
        if let date { defaults.set(date.timeIntervalSince1970, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    private func notify(title: String, body: String) {
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "bedtime.away", content: content, trigger: nil))
        }
    }
}

/// The "Away at bedtime" panel on the Tap In screen.
struct BedtimeAwayPanel: View {
    @ObservedObject private var bedtime = BedtimeAway.shared
    @ObservedObject private var tapIn = TapIn.shared

    var body: some View {
        Panel("Away at bedtime") {
            Toggle("Go Away by myself at bedtime", isOn: $bedtime.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("Tap In locks the Mac and watches the desk at bedtime, even if you forget the tag")
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "moon.zzz.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(headline)
                            .font(.body.weight(.semibold))
                        Text("At bedtime the Mac locks and Tap In watches the desk, just like tapping the tag. In the morning come back in as usual and the first tap shows your morning brief.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if bedtime.isOn {
                        if bedtime.nextIsSkipped {
                            Button("Don't skip") { bedtime.undoSkip() }
                        } else {
                            Button("Skip tonight") { bedtime.skipNext() }
                                .help("Leave the Mac unlocked at the next bedtime")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        DatePicker("Bedtime", selection: Binding(get: { bedtime.bedtimeTime }, set: { bedtime.bedtimeTime = $0 }),
                                   displayedComponents: .hourAndMinute)
                            .fixedSize()
                        Spacer(minLength: 8)
                        dayPicker
                    }
                    Stepper(value: $bedtime.warn, in: 0...15) {
                        Text(bedtime.warn == 0 ? "Lock straight away, no countdown"
                             : "Count down \(bedtime.warn) min first (with a notification; cancel from the menu bar)")
                    }
                    HStack(spacing: 12) {
                        Toggle("Wait until I've stopped using the Mac", isOn: $bedtime.idleOnly)
                        if bedtime.idleOnly {
                            Stepper(value: $bedtime.idleMinutes, in: 1...60) {
                                Text("for \(bedtime.idleMinutes) min")
                            }
                            .fixedSize()
                        }
                    }
                    // "Hey Joey, goodnight" starts the countdown straight away (TapIn/BedtimeGoodnight.swift).
                    BedtimeGoodnightSettings()
                }
                .disabled(!bedtime.isOn)
                .opacity(bedtime.isOn ? 1 : 0.55)
                HStack(spacing: 10) {
                    Text(footer)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(3)
                    Spacer()
                    if bedtime.isOn, tapIn.isOn, tapIn.state == .home {
                        Button {
                            bedtime.lockNow()
                        } label: {
                            Label("Go to bed now", systemImage: "lock.fill")
                        }
                        .help("Lock the Mac now, like tapping the tag")
                    }
                }
            }
        }
    }

    /// Seven round day buttons, starting on the week's first day.
    private var dayPicker: some View {
        let cal = Calendar.current
        let symbols = cal.veryShortWeekdaySymbols
        let order = (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: 4) {
            ForEach(order, id: \.self) { weekday in
                let on = bedtime.days.contains(weekday)
                Button {
                    if on { bedtime.days.remove(weekday) } else { bedtime.days.insert(weekday) }
                } label: {
                    Text(symbols[weekday - 1])
                        .font(.caption.weight(.semibold))
                        .frame(width: 24, height: 24)
                        .foregroundStyle(on ? Color.white : Color.secondary)
                        .background(Circle().fill(on ? Theme.accent : Color.secondary.opacity(0.15)))
                }
                .buttonStyle(.plain)
                .help("\(cal.weekdaySymbols[weekday - 1]) nights")
            }
        }
    }

    private var headline: String {
        guard bedtime.isOn else { return "Off: the Mac only locks when you leave" }
        guard let next = bedtime.nextBedtime() else { return "No nights picked" }
        return "Next: \(BedtimeAway.describe(next))"
    }

    private var footer: String {
        if let status = bedtime.status { return status }
        if !tapIn.isOn { return "Tap In is off, so nothing will lock." }
        return "It only ever locks; coming back in still needs the tag, your password or the other usual ways. Settings stay on this Mac."
    }
}

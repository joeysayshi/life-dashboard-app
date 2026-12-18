import SwiftUI
import AppKit
import Combine

/// Nightly recap on your phone: once an evening, at the time you pick, Life Dashboard sends a
/// short summary of your day to your iPhone through ntfy (the app Tap In's alerts arrive in):
/// focus time, habits done, tasks finished and time at your desk.
///
/// It goes to Tap In's private alert topic on ntfy.sh (long and random, so only your phone has
/// it). Because that sends a summary of your day off the Mac, it stays off until you switch it
/// on. Only numbers and times are sent: never task, focus or journal text, and habit names only
/// if you switch on "Name the habits still to do". It only reads Tap In's alert topic; Tap In's
/// lock, checks, alerts and topics are never changed.
/// If the Mac is asleep or Life Dashboard is closed at recap time, it still sends up to three
/// hours later; after that the day is skipped. Mac-only settings in UserDefaults (recap.*).
@MainActor
final class NightlyRecap: ObservableObject {
    static let shared = NightlyRecap()

    private enum K {
        static let on = "recap.on"
        static let minutes = "recap.minutes"
        static let focus = "recap.focus"
        static let habits = "recap.habits"
        static let habitNames = "recap.habitNames"
        static let tasks = "recap.tasks"
        static let desk = "recap.desk"
        /// Breathing breaks finished that day (13 Dec; off at first).
        static let breathe = "recap.breathe"
        /// Joey timers that rang and stopwatch time and laps (13 Dec; off at first).
        static let timers = "recap.timers"
        static let quiet = "recap.quiet"
        static let sentDay = "recap.sentDay"
        static let last = "recap.last"
    }

    /// How late it still sends when the Mac was asleep at recap time.
    static let lateWindow: TimeInterval = 3 * 3600

    /// Send the recap each evening (off by default: it sends a summary of your day to ntfy.sh).
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on); check() } }
    /// When to send, in minutes after midnight (21:00 = 1260).
    @Published var minutes: Int { didSet { defaults.set(minutes, forKey: K.minutes) } }
    /// What goes in it.
    @Published var focus: Bool { didSet { defaults.set(focus, forKey: K.focus) } }
    @Published var habits: Bool { didSet { defaults.set(habits, forKey: K.habits) } }
    @Published var habitNames: Bool { didSet { defaults.set(habitNames, forKey: K.habitNames) } }
    @Published var tasks: Bool { didSet { defaults.set(tasks, forKey: K.tasks) } }
    @Published var desk: Bool { didSet { defaults.set(desk, forKey: K.desk) } }
    /// Breathing breaks finished that day, from BreatheHistory (Views/Today/TodayBreathe.swift).
    @Published var breathe: Bool { didSet { defaults.set(breathe, forKey: K.breathe) } }
    /// Joey timers that rang and stopwatch time and laps, from TimerHistory (Services/TimerHistory.swift).
    @Published var timers: Bool { didSet { defaults.set(timers, forKey: K.timers) } }
    /// Arrives without a sound (ntfy's low priority).
    @Published var quiet: Bool { didSet { defaults.set(quiet, forKey: K.quiet) } }

    /// What happened last time, in a few words.
    @Published private(set) var last: String? { didSet { defaults.set(last, forKey: K.last) } }
    @Published private(set) var sending = false

    /// The day (Day.key) whose recap has already gone.
    private(set) var sentDay: String { didSet { defaults.set(sentDay, forKey: K.sentDay) } }
    /// After a failed send, waits a while before trying again.
    private var retryAfter: Date? = nil

    private let defaults = UserDefaults.standard
    private var timer: Timer?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            K.on: false, K.minutes: 21 * 60, K.focus: true, K.habits: true, K.habitNames: false,
            K.tasks: true, K.desk: true, K.quiet: true, K.breathe: false, K.timers: false,
        ])
        isOn = d.bool(forKey: K.on)
        minutes = max(0, min(24 * 60 - 1, d.integer(forKey: K.minutes)))
        focus = d.bool(forKey: K.focus)
        habits = d.bool(forKey: K.habits)
        habitNames = d.bool(forKey: K.habitNames)
        tasks = d.bool(forKey: K.tasks)
        desk = d.bool(forKey: K.desk)
        breathe = d.bool(forKey: K.breathe)
        timers = d.bool(forKey: K.timers)
        quiet = d.bool(forKey: K.quiet)
        last = d.string(forKey: K.last)
        sentDay = d.string(forKey: K.sentDay) ?? ""

        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        // Catches up straight after the Mac wakes, if recap time passed while it slept.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(20))
                self?.check()
            }
        }
    }

    // MARK: When

    /// Recap time on a given day.
    private func recapTime(on day: Date) -> Date? {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }

    /// The day whose recap is due now (today's, or last night's just after midnight), if any.
    private func dueDay(now: Date = Date()) -> Date? {
        for back in 0...1 {
            let day = Day.adding(-back, to: Day.start(now))
            guard let time = recapTime(on: day) else { continue }
            if time <= now, now < time.addingTimeInterval(Self.lateWindow) { return day }
        }
        return nil
    }

    /// The next recap still to go: "9:00 pm today", "9:00 pm tomorrow".
    func nextDescription(now: Date = Date()) -> String {
        let today = Day.start(now)
        if let due = dueDay(now: now), Day.key(due) != sentDay { return "any moment now" }
        let day: Date
        if let time = recapTime(on: today), time > now { day = today } else { day = Day.adding(1, to: today) }
        let time = recapTime(on: day)?.formatted(date: .omitted, time: .shortened) ?? ""
        return Day.isSameDay(day, today) ? "\(time) today" : "\(time) tomorrow"
    }

    var recapTimeOfDay: Date {
        get { recapTime(on: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            minutes = (parts.hour ?? 21) * 60 + (parts.minute ?? 0)
        }
    }

    /// The alert topic Tap In set up; empty until alerts are set up.
    var hasTopic: Bool { !TapIn.shared.alertTopic.isEmpty }

    var includesSomething: Bool { focus || habits || tasks || desk || breathe || timers }

    // MARK: Checking

    /// Runs every minute: sends the recap once its time has come.
    func check() {
        guard isOn, !sending, includesSomething else { return }
        guard let day = dueDay() else { return }
        let key = Day.key(day)
        guard key != sentDay else { return }
        if let retryAfter, Date() < retryAfter { return }
        guard hasTopic else {
            last = "Couldn't send: set up Tap In alerts first (Tap In screen, Alerts)."
            retryAfter = Date().addingTimeInterval(30 * 60)
            return
        }
        Task { await send(for: day, automatic: true) }
    }

    /// Sends the recap for a day now (the Send now button sends today's so far).
    func send(for day: Date = Date(), automatic: Bool = false) async {
        guard !sending else { return }
        let topic = TapIn.shared.alertTopic
        guard !topic.isEmpty else {
            last = "Couldn't send: set up Tap In alerts first (Tap In screen, Alerts)."
            return
        }
        sending = true
        let recap = message(for: day)
        let problem = await Self.post(topic: topic, title: recap.title, body: recap.body, quiet: quiet)
        sending = false
        let now = Date().formatted(date: .omitted, time: .shortened)
        if let problem {
            last = "Couldn't send at \(now): \(problem)"
            if automatic { retryAfter = Date().addingTimeInterval(10 * 60) }
        } else {
            last = automatic ? "Sent \(Self.dayName(day))'s recap at \(now)." : "Sent a recap of \(Self.dayName(day)) so far at \(now)."
            if automatic { sentDay = Day.key(day); retryAfter = nil }
        }
    }

    // MARK: The message

    /// The title and lines that go to your phone.
    func message(for day: Date) -> (title: String, body: String) {
        let store = AppStore.shared
        var lines: [String] = []

        if focus {
            let total = store.focusMinutes(on: day)
            let sessions = store.focusSessions(on: day).count
            var line = total == 0 ? "Focus: none today"
                : "Focus: \(DeskTime.text(Double(total * 60))) in \(sessions) \(sessions == 1 ? "session" : "sessions")"
            // Compared with the last seven days that had any focus.
            let before = Day.last(7, ending: Day.adding(-1, to: day)).map { store.focusMinutes(on: $0) }.filter { $0 > 0 }
            if total > 0, !before.isEmpty {
                let usual = Double(before.reduce(0, +)) / Double(before.count)
                let difference = Double(total) - usual
                if abs(difference) >= 15 {
                    line += " (\(DeskTime.text(abs(difference) * 60)) \(difference > 0 ? "more" : "less") than usual)"
                } else {
                    line += " (about your usual)"
                }
            }
            lines.append(line)
        }

        if habits {
            let due = store.habits(scheduledOn: day)
            if due.isEmpty {
                lines.append("Habits: none due today")
            } else {
                let done = due.filter { $0.isDone(on: day) }
                var line = done.count == due.count ? "Habits: all \(due.count) done"
                    : "Habits: \(done.count) of \(due.count) done"
                if habitNames {
                    let left = due.filter { !$0.isDone(on: day) }.map(\.name)
                    if !left.isEmpty {
                        let shown = left.prefix(4).joined(separator: ", ")
                        line += " (still to do: \(shown)\(left.count > 4 ? " and \(left.count - 4) more" : ""))"
                    }
                }
                lines.append(line)
            }
        }

        if tasks {
            let count = store.tasksCompleted(on: day)
            lines.append(count == 0 ? "Tasks: none finished" : "Tasks: \(count) finished")
        }

        if desk, DeskTime.shared.isOn {
            // Brings today's count up to this minute first.
            if Day.isSameDay(day, Date()) { DeskTime.shared.check(now: TapIn.shared.state) }
            let totals = DeskTime.shared.totals(on: day)
            if totals.home + totals.away >= 60 {
                var line = "At your desk: \(DeskTime.text(totals.home)), away \(DeskTime.text(totals.away))"
                if let firstIn = totals.firstIn {
                    line += " (in at \(firstIn.formatted(date: .omitted, time: .shortened)))"
                }
                lines.append(line)
            }
        }

        if breathe {
            // Only the count and minutes go: "Breathing: 2 breaks, 5 min (3 days in a row)".
            let history = BreatheHistory.shared
            let count = history.count(on: day)
            if count == 0 {
                lines.append("Breathing: no breaks today")
            } else {
                var line = "Breathing: \(count) \(count == 1 ? "break" : "breaks")"
                let minutes = history.minutes(on: day)
                if minutes > 0 { line += ", \(minutes) min" }
                // Days in a row with at least one break, ending on this day.
                var run = 1
                var back = Day.adding(-1, to: day)
                while run < 60, history.count(on: back) > 0 {
                    run += 1
                    back = Day.adding(-1, to: back)
                }
                if run >= 2 { line += " (\(run) days in a row)" }
                lines.append(line)
            }
        }

        if timers {
            // Only counts and lengths go, never timer names:
            // "Timers: 2 timers rang (16 min) · stopwatch 12 min 30 s timed, 4 laps".
            lines.append(TimerHistory.shared.recapLine(on: day))
        }

        if lines.isEmpty { lines.append("Nothing recorded today.") }
        let title = "Your day: " + day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return (title, lines.joined(separator: "\n"))
    }

    private static func dayName(_ day: Date) -> String {
        if Day.isSameDay(day, Date()) { return "today" }
        if Day.isSameDay(day, Day.adding(-1, to: Date())) { return "yesterday" }
        return day.formatted(.dateTime.weekday(.wide))
    }

    /// Posts the recap to ntfy. Returns nil when it went, or what went wrong.
    /// Also used by the year in review (YearRecap.swift), with its own tag.
    static func post(topic: String, title: String, body: String, quiet: Bool, tags: String = "crescent_moon") async -> String? {
        var request = URLRequest(url: PushAlert.server.appendingPathComponent(topic))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(title, forHTTPHeaderField: "Title")
        request.setValue(quiet ? "2" : "3", forHTTPHeaderField: "Priority")
        request.setValue(tags, forHTTPHeaderField: "Tags")
        request.httpBody = Data(body.utf8)
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(status) ? nil : "ntfy answered with error \(status)."
        } catch {
            return "couldn't reach ntfy (\(error.localizedDescription))."
        }
    }
}

// MARK: - Review screen

/// The "Nightly recap on your phone" panel at the foot of the Review screen.
struct NightlyRecapPanel: View {
    @ObservedObject private var recap = NightlyRecap.shared
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var tapIn = TapIn.shared

    var body: some View {
        Panel("Nightly recap on your phone") {
            Toggle("Send a nightly recap", isOn: $recap.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("Each evening, a summary of your day arrives in ntfy on your phone")
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "moon.stars.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(headline)
                            .font(.body.weight(.semibold))
                        Text("Each evening your iPhone gets a short summary of the day in the ntfy app, where Tap In's alerts arrive. It goes through ntfy.sh to your private alert topic, and only numbers are sent.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button {
                        Task { await recap.send() }
                    } label: {
                        Label(recap.sending ? "Sending…" : "Send now", systemImage: "paperplane.fill")
                    }
                    .disabled(recap.sending || !recap.hasTopic || !recap.includesSomething)
                    .help("Send today's recap so far to your phone now")
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        DatePicker("Send at", selection: Binding(get: { recap.recapTimeOfDay }, set: { recap.recapTimeOfDay = $0 }),
                                   displayedComponents: .hourAndMinute)
                            .fixedSize()
                        Spacer(minLength: 8)
                        Toggle("Quiet (no sound)", isOn: $recap.quiet)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12, alignment: .leading)],
                              alignment: .leading, spacing: 8) {
                        Toggle("Focus time", isOn: $recap.focus)
                        Toggle("Habits done", isOn: $recap.habits)
                        Toggle("Tasks finished", isOn: $recap.tasks)
                        Toggle("Time at your desk", isOn: $recap.desk)
                        Toggle("Breathing breaks", isOn: $recap.breathe)
                            .help("How many guided breathing breaks you finished, their minutes and your run of days")
                        Toggle("Timers and stopwatch", isOn: $recap.timers)
                            .help("How many of Joey's timers rang and for how long, and the stopwatch's time and laps (never timer names)")
                    }
                    Toggle("Name the habits still to do (sends their names)", isOn: $recap.habitNames)
                        .disabled(!recap.habits)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("PREVIEW, TODAY SO FAR")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    let preview = recap.message(for: Date())
                    Label(preview.title, systemImage: "moon.fill")
                        .font(.callout.weight(.semibold))
                    Text(recap.includesSomething ? preview.body : "Pick at least one thing to include.")
                        .font(.callout)
                        .foregroundStyle(recap.includesSomething ? Color.primary : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))

                HStack(spacing: 10) {
                    Text(footer)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(3)
                    Spacer()
                    if !recap.hasTopic {
                        Button("Set up alerts") { Router.shared.pane = .tapIn }
                            .help("Tap In's Alerts panel shows the ntfy topic to subscribe to on your phone")
                    }
                }

                // Year in review on your phone: the "Your year" summary on 31 Dec (YearRecap.swift).
                YearRecapSection()
            }
        }
    }

    private var headline: String {
        guard recap.isOn else { return "Off: nothing is sent" }
        guard recap.includesSomething else { return "On, but nothing is picked to include" }
        return "Next recap: \(recap.nextDescription())"
    }

    private var footer: String {
        if !recap.hasTopic { return "Set up Tap In alerts first: subscribe to your alert topic in the ntfy app on your iPhone." }
        if let last = recap.last { return last }
        return "If the Mac is asleep at recap time it sends when it wakes, up to three hours late. Settings stay on this Mac."
    }
}

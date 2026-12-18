import SwiftUI
import AppKit
import UserNotifications

/// The notification category for the Sunday evening area goal reminder, so the notification
/// delegate (Views/HabitNudge.swift) shows it while Life Dashboard is in front, opens Focus on a
/// click and handles its "Start a block" button.
let focusAreaGoalCategory = "focus.areaGoal"
/// The "Start a block" button on the reminder.
let focusAreaGoalStart = "focus.areaGoal.start"

/// Area goal reminder (23 Nov): one Mac notification on Sunday evening when an area goal's run of
/// weeks in a row would end tonight, saying how much is left for each ("Mind: 1 h 15 min to go to
/// make it 5 weeks in a row"). Only areas with a run going (at least `minRun` weeks) that aren't
/// reached yet this week count; nothing comes when every run is safe. "Start a block" on the
/// notification starts a focus block on the area that needs it most, just long enough to reach
/// the goal (like the welcome screen's ▶). Numbers come from the Focus screen's Area goals panel
/// (FocusAreaGoals.progress and FocusAreaGoalRuns.runs), so they always agree, the block running
/// now included. Once a week at most; if the Mac sleeps through the time it comes when it wakes,
/// Sunday only. Off by default. Mac-only settings in UserDefaults (focusAreaGoals.remind*);
/// nothing goes online.
@MainActor
final class FocusAreaGoalReminder: ObservableObject {
    static let shared = FocusAreaGoalReminder()

    private enum K {
        static let on = "focusAreaGoals.remind"
        static let minutes = "focusAreaGoals.remindMinutes"
        static let minRun = "focusAreaGoals.remindMinRun"
        static let sound = "focusAreaGoals.remindSound"
        static let handledWeek = "focusAreaGoals.remindHandledWeek"
        static let last = "focusAreaGoals.remindLast"
        static let startArea = "area"
        static let startMinutes = "minutes"
    }

    /// Run lengths the reminder can wait for before it starts coming.
    static let minChoices = [1, 2, 3, 4]

    /// The Sunday evening notification (off by default).
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on); if isOn { prepare() } } }
    /// When to remind on Sunday, in minutes after midnight (18:00 = 1080).
    @Published var minutes: Int { didSet { defaults.set(minutes, forKey: K.minutes) } }
    /// Only remind for runs at least this many weeks long.
    @Published var minRun: Int { didSet { defaults.set(minRun, forKey: K.minRun) } }
    @Published var sound: Bool { didSet { defaults.set(sound, forKey: K.sound) } }
    /// What happened last time, for the settings.
    @Published private(set) var last: String?

    private let defaults = UserDefaults.standard
    private var timer: Timer?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [K.on: false, K.minutes: 18 * 60, K.minRun: 1, K.sound: true])
        isOn = d.bool(forKey: K.on)
        minutes = max(0, min(24 * 60 - 1, d.integer(forKey: K.minutes)))
        minRun = max(1, d.integer(forKey: K.minRun))
        sound = d.bool(forKey: K.sound)
        last = d.string(forKey: K.last)

        if isOn { registerCategory() }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in FocusAreaGoalReminder.shared.check() }
        }
        // Catches up straight after the Mac wakes, if reminder time passed while it slept (Sunday only).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(35))
                FocusAreaGoalReminder.shared.check()
            }
        }
    }

    // MARK: What's at risk

    /// One area whose run would end tonight.
    struct AtRisk {
        var area: LifeArea
        /// Weeks in a row so far (this week not reached yet).
        var run: Int
        var atLimit: Bool
        /// Minutes still to go this week.
        var left: Int
    }

    /// Areas with a run of at least `minRun` weeks that aren't reached yet this week, longest run first.
    func atRisk(minRun: Int? = nil) -> [AtRisk] {
        guard WeeklyAreaGoals.hasGoals else { return [] }
        let need = minRun ?? self.minRun
        let rings = FocusAreaGoals.shared.progress(store: AppStore.shared, timer: FocusTimer.shared).rings
        let runs = FocusAreaGoalRuns.runs()
        return rings.compactMap { ring -> AtRisk? in
            guard !ring.reached, let run = runs[ring.area.rawValue], run.current >= need else { return nil }
            return AtRisk(area: ring.area, run: run.current, atLimit: run.atLimit, left: ring.left)
        }
        .sorted { $0.run != $1.run ? $0.run > $1.run : $0.left < $1.left }
    }

    // MARK: When

    var remindTimeOfDay: Date {
        get { remindTime(on: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            minutes = (parts.hour ?? 18) * 60 + (parts.minute ?? 0)
        }
    }

    private func remindTime(on day: Date) -> Date? {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }

    /// Once a minute: on Sunday at reminder time, once a week, if a long enough run would end tonight.
    func check(now: Date = Date()) {
        guard isOn, Day.weekday(now) == 1 else { return }
        let week = Day.key(WeeklyReview.weekStart(now))
        guard defaults.string(forKey: K.handledWeek) != week else { return }
        guard let time = remindTime(on: now), now >= time else { return }
        defaults.set(week, forKey: K.handledWeek)

        guard WeeklyAreaGoals.hasGoals else {
            note("No reminder this Sunday: there are no area goals.")
            return
        }
        let risky = atRisk()
        guard !risky.isEmpty else {
            note("No reminder this Sunday: every run was safe.")
            return
        }
        post(risky, now: now, trial: false)
    }

    /// Shows the reminder now, as it would look tonight, for "Try it".
    func tryIt() {
        prepare()
        var risky = atRisk(minRun: 1)
        if risky.isEmpty {
            // Nothing at risk right now: show what it would look like with the first goal.
            let rings = FocusAreaGoals.shared.progress(store: AppStore.shared, timer: FocusTimer.shared).rings
            if let ring = rings.first(where: { !$0.reached }) ?? rings.first {
                risky = [AtRisk(area: ring.area, run: 3, atLimit: false, left: max(15, ring.left))]
            }
        }
        guard !risky.isEmpty else {
            note("Add an area goal on this panel first, then try it.")
            return
        }
        post(risky, now: Date(), trial: true)
    }

    /// The words of a reminder.
    func words(_ risky: [AtRisk]) -> (title: String, body: String) {
        let title: String
        if risky.count == 1, let one = risky.first {
            title = one.run == 1 ? "Keep your \(one.area.title) goal going" : "Keep your \(one.area.title) run going"
        } else {
            title = "\(risky.count) area goal runs end tonight"
        }
        let lines = risky.prefix(4).map { item -> String in
            let left = FocusAreaGoals.text(item.left)
            let next = FocusAreaGoalRuns.weeksText(item.run + 1)
            return "\(item.area.title): \(left) to go to make it \(next) in a row."
        }
        var body = lines.joined(separator: "\n")
        if risky.count > 4 { body += "\nAnd \(risky.count - 4) more." }
        return (title, body)
    }

    private func post(_ risky: [AtRisk], now: Date, trial: Bool) {
        registerCategory()
        let words = words(risky)
        let content = UNMutableNotificationContent()
        content.title = words.title
        content.body = words.body
        content.categoryIdentifier = focusAreaGoalCategory
        if let first = risky.first {
            content.userInfo = [K.startArea: first.area.rawValue,
                                K.startMinutes: WelcomeAreaGoalRuns.blockMinutes(first.left)]
        }
        if sound { content.sound = .default }
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
                await MainActor.run { FocusAreaGoalReminder.shared.note("Couldn't show the reminder: notifications for Life Dashboard are turned off in System Settings, Notifications.") }
                return
            }
            try? await center.add(UNNotificationRequest(identifier: "focus.areaGoal", content: content, trigger: nil))
        }
        let time = now.formatted(date: .omitted, time: .shortened)
        let names = risky.map(\.area.title).joined(separator: ", ")
        note(trial ? "Sent a test reminder at \(time)." : "Last reminder: Sunday \(now.formatted(.dateTime.day().month(.abbreviated))) at \(time), for \(names).")
    }

    // MARK: Notification

    /// The reminder's "Start a block" button, alongside the other categories already registered.
    nonisolated static var category: UNNotificationCategory {
        let start = UNNotificationAction(identifier: focusAreaGoalStart, title: "Start a block", options: [.foreground])
        return UNNotificationCategory(identifier: focusAreaGoalCategory, actions: [start], intentIdentifiers: [], options: [])
    }

    /// Adds this category to whatever's registered, without replacing the others.
    private func registerCategory() {
        UNUserNotificationCenter.current().getNotificationCategories { existing in
            var all = existing.filter { $0.identifier != focusAreaGoalCategory }
            all.insert(FocusAreaGoalReminder.category)
            UNUserNotificationCenter.current().setNotificationCategories(all)
        }
    }

    /// Asks for notification permission once the reminder is switched on.
    private func prepare() {
        registerCategory()
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    /// A click opens the Focus screen; "Start a block" also starts a block on the area that needs it most.
    /// `areaRaw` and `blockMinutes` come from the notification's userInfo (see startInfo).
    func handle(start: Bool, areaRaw: String?, blockMinutes: Int?) {
        if start, let raw = areaRaw, let area = LifeArea(rawValue: raw) {
            FocusQuickStart.start(label: "", minutes: max(5, blockMinutes ?? 30), area: area)
        }
        Router.shared.pane = .focus
        TapIn.openMainWindow()
    }

    /// Reads the area and length a reminder carries, for the notification delegate.
    nonisolated static func startInfo(_ userInfo: [AnyHashable: Any]) -> (area: String?, minutes: Int?) {
        (userInfo["area"] as? String, userInfo["minutes"] as? Int)
    }

    private func note(_ text: String) {
        last = text
        defaults.set(text, forKey: K.last)
    }
}

// MARK: - Settings (inside the Area goals panel)

/// "Remind me on Sunday evening…" in the Area goals panel's Settings.
struct FocusAreaGoalReminderSettings: View {
    @ObservedObject private var reminder = FocusAreaGoalReminder.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Toggle("Remind me on Sunday evening when a run would end", isOn: $reminder.isOn)
                    .help("One notification on Sunday when an area goal you've been reaching week after week isn't reached yet this week, with how much is left")
                Spacer(minLength: 8)
                Button {
                    reminder.tryIt()
                } label: {
                    Label("Try it", systemImage: "bell")
                }
                .controlSize(.small)
                .help("Show the reminder now, as it would look on Sunday")
            }
            if reminder.isOn {
                HStack(spacing: 12) {
                    DatePicker("At", selection: Binding(get: { reminder.remindTimeOfDay }, set: { reminder.remindTimeOfDay = $0 }),
                               displayedComponents: .hourAndMinute)
                        .fixedSize()
                    Picker("Once the run is", selection: $reminder.minRun) {
                        ForEach(FocusAreaGoalReminder.minChoices, id: \.self) { n in
                            Text(n == 1 ? "1 week" : "\(n) weeks").tag(n)
                        }
                    }
                    .fixedSize()
                    Toggle("Sound", isOn: $reminder.sound)
                }
                .padding(.leading, 20)
                Text("\"Start a block\" on the notification starts a focus block on the area that needs it most, just long enough to reach the goal.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let last = reminder.last {
                Text(last)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

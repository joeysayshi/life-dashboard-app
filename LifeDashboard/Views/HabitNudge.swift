import SwiftUI
import AppKit
import Combine
import UserNotifications

/// The notification category for habit nudges, so the notification delegate can tell them apart.
private let habitNudgeCategory = "habit.nudge"
private let habitNudgeLater = "habit.nudge.later"

/// Habit nudge: one Mac notification in the evening listing the habits still to do today.
/// It only comes when something is left (nothing on days everything is ticked or nothing is due),
/// at most once a day, plus once more if you press "Later" on it. Clicking it opens the Habits
/// screen. With "Wait until I'm home" on, it holds off while Tap In has you away and comes when
/// you tap back in (until midnight). If the Mac is asleep at nudge time it comes when it wakes.
/// Off by default. Mac-only settings in UserDefaults (habitNudge.*); reads the same habits as
/// the Habits screen and nothing goes online.
@MainActor
final class HabitNudge: ObservableObject {
    static let shared = HabitNudge()

    private enum K {
        static let on = "habitNudge.on"
        static let minutes = "habitNudge.minutes"
        static let waitForHome = "habitNudge.waitForHome"
        static let names = "habitNudge.names"
        static let sound = "habitNudge.sound"
        static let laterMinutes = "habitNudge.laterMinutes"
        static let handledDay = "habitNudge.handledDay"
        static let snoozeUntil = "habitNudge.snoozeUntil"
        static let last = "habitNudge.last"
    }

    /// How long "Later" waits, in minutes, as offered in the panel.
    static let laterChoices = [30, 60, 90, 120]

    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on); if isOn { prepare() } } }
    /// When to nudge, in minutes after midnight (20:00 = 1200).
    @Published var minutes: Int { didSet { defaults.set(minutes, forKey: K.minutes) } }
    /// Hold the nudge while Tap In has you away, and send it when you tap back in.
    @Published var waitForHome: Bool { didSet { defaults.set(waitForHome, forKey: K.waitForHome) } }
    /// Name the habits in the notification (otherwise just how many are left).
    @Published var names: Bool { didSet { defaults.set(names, forKey: K.names) } }
    @Published var sound: Bool { didSet { defaults.set(sound, forKey: K.sound) } }
    /// How long the "Later" button on the notification waits.
    @Published var laterMinutes: Int { didSet { defaults.set(laterMinutes, forKey: K.laterMinutes) } }
    /// What happened last time, for the panel's footer.
    @Published private(set) var last: String?

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private let notifications = HabitNudgeNotifications()
    private var watching: AnyCancellable?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            K.on: false, K.minutes: 20 * 60, K.waitForHome: true, K.names: true, K.sound: true, K.laterMinutes: 60,
        ])
        isOn = d.bool(forKey: K.on)
        minutes = max(0, min(24 * 60 - 1, d.integer(forKey: K.minutes)))
        waitForHome = d.bool(forKey: K.waitForHome)
        names = d.bool(forKey: K.names)
        sound = d.bool(forKey: K.sound)
        laterMinutes = max(5, d.integer(forKey: K.laterMinutes))
        last = d.string(forKey: K.last)

        // Clicking a nudge opens Habits; "Later" asks again. Other notifications behave as before.
        UNUserNotificationCenter.current().delegate = notifications
        if isOn { prepare() }

        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in HabitNudge.shared.check() }
        }
        // Catches up straight after the Mac wakes, if nudge time passed while it slept.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(20))
                HabitNudge.shared.check()
            }
        }
        // Coming home: a held nudge goes out a little after the welcome screen (Tap In is only read).
        watching = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .filter { $0 == .home }
            .sink { _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(30))
                    HabitNudge.shared.check()
                }
            }
    }

    /// Registers the "Later" button and asks for permission to show notifications.
    private func prepare() {
        let center = UNUserNotificationCenter.current()
        let later = UNNotificationAction(identifier: habitNudgeLater, title: "Later", options: [])
        let category = UNNotificationCategory(identifier: habitNudgeCategory, actions: [later], intentIdentifiers: [], options: [])
        // Keeps the area goal reminder's "Start a block" button too (Views/Today/FocusAreaGoalReminder.swift).
        // And the morning "Due today" Tick / Tomorrow buttons (Views/Today/DueMorning.swift).
        center.setNotificationCategories([category, FocusAreaGoalReminder.category, DueMorning.category])
        Task { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
    }

    // MARK: When

    private func nudgeTime(on day: Date) -> Date? {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }

    var nudgeTimeOfDay: Date {
        get { nudgeTime(on: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            minutes = (parts.hour ?? 20) * 60 + (parts.minute ?? 0)
        }
    }

    /// Habits due today and not yet ticked, longest streak first (those have the most to lose).
    func left(on day: Date = Date()) -> [Habit] {
        AppStore.shared.habits(scheduledOn: day)
            .filter { !$0.isDone(on: day) }
            .sorted { $0.streak(asOf: day) > $1.streak(asOf: day) }
    }

    /// Whether Tap In has you away right now (only counts when Tap In is on).
    private var isAway: Bool {
        TapIn.shared.isOn && TapIn.shared.state == .away
    }

    /// One line for the panel: when the next nudge is.
    func nextDescription(now: Date = Date()) -> String {
        let today = Day.key(now)
        let time = nudgeTime(on: now)?.formatted(date: .omitted, time: .shortened) ?? ""
        let snooze = defaults.double(forKey: K.snoozeUntil)
        if snooze > now.timeIntervalSince1970, Day.isSameDay(Date(timeIntervalSince1970: snooze), now) {
            return "Asking again at " + Date(timeIntervalSince1970: snooze).formatted(date: .omitted, time: .shortened)
        }
        if defaults.string(forKey: K.handledDay) == today || (nudgeTime(on: now).map { $0 <= now } ?? false) {
            if defaults.string(forKey: K.handledDay) != today, !left(on: now).isEmpty {
                return isAway && waitForHome ? "Waiting until you're home" : "Any moment now"
            }
            return "Next nudge: \(time) tomorrow, if any habits are left"
        }
        return "Next nudge: \(time) today, if any habits are left"
    }

    // MARK: Checking

    func check(now: Date = Date()) {
        guard isOn else { return }
        let today = Day.key(now)
        guard let time = nudgeTime(on: now), now >= time else { return }

        if defaults.string(forKey: K.handledDay) == today {
            // Already nudged today: only a "Later" can bring it back.
            let snooze = defaults.double(forKey: K.snoozeUntil)
            guard snooze > 0, now.timeIntervalSince1970 >= snooze,
                  Day.isSameDay(Date(timeIntervalSince1970: snooze), now) else { return }
            if waitForHome && isAway { return }
            defaults.removeObject(forKey: K.snoozeUntil)
            post(left(on: now), now: now, again: true)
            return
        }

        let todo = left(on: now)
        if todo.isEmpty {
            // Everything done (or nothing due): nothing to say today.
            defaults.set(today, forKey: K.handledDay)
            note("No nudge on \(now.formatted(.dateTime.weekday(.wide))): every habit was done by \(time.formatted(date: .omitted, time: .shortened)).")
            return
        }
        if waitForHome && isAway { return }
        defaults.set(today, forKey: K.handledDay)
        post(todo, now: now, again: false)
    }

    /// Sends a nudge now, whatever the time, for "Try it".
    func tryIt() {
        prepare()
        post(left(), now: Date(), again: false, trial: true)
    }

    /// "Later" on the notification: ask again after the chosen wait, the same evening.
    func later() {
        let until = Date().addingTimeInterval(TimeInterval(laterMinutes * 60))
        guard Day.isSameDay(until, Date()) else {
            note("Asked for later, but that would be after midnight, so no more nudges today.")
            return
        }
        defaults.set(until.timeIntervalSince1970, forKey: K.snoozeUntil)
        note("You pressed Later. Asking again at \(until.formatted(date: .omitted, time: .shortened)) if anything's still left.")
        objectWillChange.send()
    }

    /// Opens the Habits screen (clicking the notification).
    func openHabits() {
        Router.shared.pane = .habits
        TapIn.openMainWindow()
    }

    // MARK: The notification

    /// The words of a nudge for these habits.
    func message(for todo: [Habit], now: Date = Date()) -> (title: String, body: String) {
        guard !todo.isEmpty else {
            return ("All habits done", "Nothing left today. Nice work.")
        }
        let count = todo.count
        let title = count == 1 ? "1 habit still to do" : "\(count) habits still to do"
        guard names else {
            return (title, count == 1 ? "There's one habit left for today." : "There are \(count) habits left for today.")
        }
        let shown = todo.prefix(4).map(\.name)
        var body = ListFormatter.localizedString(byJoining: Array(shown))
        if count > shown.count { body += " and \(count - shown.count) more" }
        body += "."
        if let top = todo.first {
            let streak = top.streak(asOf: now)
            if streak >= 3 { body += " Keep your \(streak)-day \(top.name) streak going." }
        }
        return (title, body)
    }

    private func post(_ todo: [Habit], now: Date, again: Bool, trial: Bool = false) {
        guard !todo.isEmpty || trial else { return }
        let words = message(for: todo, now: now)
        let content = UNMutableNotificationContent()
        content.title = words.title
        content.body = words.body
        content.categoryIdentifier = habitNudgeCategory
        if sound { content.sound = .default }
        let id = "habit.nudge"
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
                await MainActor.run { HabitNudge.shared.note("Couldn't show the nudge: notifications for Life Dashboard are turned off in System Settings, Notifications.") }
                return
            }
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
        let when = now.formatted(date: .omitted, time: .shortened)
        if trial {
            note("Sent a test nudge at \(when).")
        } else {
            note("Last nudge: \(when) \(Day.isSameDay(now, Date()) ? "today" : now.formatted(.dateTime.weekday(.wide)))" +
                 (again ? " (after Later)" : "") + ", \(todo.count) left.")
        }
    }

    private func note(_ text: String) {
        last = text
        defaults.set(text, forKey: K.last)
    }
}

/// Handles clicks on habit nudges. Other notifications from the app are left as they were:
/// not shown while Life Dashboard is in front, and a click just brings the app forward.
final class HabitNudgeNotifications: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let category = notification.request.content.categoryIdentifier
        // Habit nudges and the weekly, monthly and yearly reviews show even while Life Dashboard is in front.
        if category == habitNudgeCategory || category == weeklyReviewCategory || category == monthlyReviewCategory
            || category == yearlyReviewCategory || category == focusStreakCategory || category == focusAreaGoalCategory
            || category == dueMorningCategory || category == photosToCheckCategory
            || category == photosToCheckUndoCategory {
            completionHandler([.banner, .list, .sound])
        } else if category == joeyTimerDoneCategory || category == joeyTimerPausedCategory {
            // A finished Joey timer with its buttons (Services/JoeyTimerDoneButtons.swift) shows even while
            // Life Dashboard is in front; the Glass sound has already played, so no second sound.
            completionHandler([.banner, .list])
        } else {
            completionHandler([])
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let category = response.notification.request.content.categoryIdentifier
        let action = response.actionIdentifier
        if category == habitNudgeCategory {
            Task { @MainActor in
                if action == habitNudgeLater {
                    HabitNudge.shared.later()
                } else if action == UNNotificationDefaultActionIdentifier {
                    HabitNudge.shared.openHabits()
                }
            }
        } else if category == weeklyReviewCategory {
            // Weekly review (Views/WeeklyReview.swift): a click opens the Review screen.
            if action == UNNotificationDefaultActionIdentifier {
                Task { @MainActor in WeeklyReview.shared.open() }
            }
        } else if category == monthlyReviewCategory {
            // Monthly review on the 1st (Views/MonthlyWrapUp.swift): a click opens the Review screen.
            if action == UNNotificationDefaultActionIdentifier {
                Task { @MainActor in MonthlyWrapUp.shared.open() }
            }
        } else if category == yearlyReviewCategory {
            // Yearly review on 31 Dec (Views/YearlyReview.swift): a click opens the Review screen.
            if action == UNNotificationDefaultActionIdentifier {
                Task { @MainActor in YearlyReview.shared.open() }
            }
        } else if category == focusStreakCategory {
            // Focus streak reminder (Views/Today/FocusGoalStreak.swift): a click opens the Focus screen.
            if action == UNNotificationDefaultActionIdentifier {
                Task { @MainActor in FocusStreak.shared.openFocus() }
            }
        } else if category == focusAreaGoalCategory {
            // Area goal reminder on Sunday (Views/Today/FocusAreaGoalReminder.swift): a click opens Focus,
            // "Start a block" also starts a block on the area that needs it most.
            if action == UNNotificationDefaultActionIdentifier || action == focusAreaGoalStart {
                let info = FocusAreaGoalReminder.startInfo(response.notification.request.content.userInfo)
                let start = action == focusAreaGoalStart
                let area = info.area
                let minutes = info.minutes
                Task { @MainActor in FocusAreaGoalReminder.shared.handle(start: start, areaRaw: area, blockMinutes: minutes) }
            }
        } else if category == dueMorningCategory {
            // Morning "Due today" (Views/Today/DueMorning.swift): a click opens Today; Tick and Tomorrow
            // change the top line and the next one comes up quietly.
            let item = DueMorning.itemID(response.notification.request.content.userInfo)
            Task { @MainActor in await DueMorning.shared.handle(action: action, itemID: item) }
        } else if category == photosToCheckCategory {
            // "Photos to check" after tapping in (TapIn/NotifyPhotosToCheck.swift): a click opens
            // Visitor history on Not checked (nothing while Away).
            // "Open" does the same; "Later" asks once more later (TapIn/NotifyPhotosToCheckButtons.swift).
            if action == UNNotificationDefaultActionIdentifier || action == photosToCheckOpen {
                Task { @MainActor in NotifyPhotosToCheck.shared.open() }
            } else if action == photosToCheckLater {
                Task { @MainActor in NotifyPhotosToCheckButtons.shared.later() }
            } else if action == photosToCheckMe || action == photosToCheckNotMe {
                // "Me" and "Not me" when only one photo was waiting (TapIn/NotifyPhotosToCheckAnswer.swift).
                let photo = NotifyPhotosToCheckAnswer.photoName(response.notification.request.content.userInfo)
                let isMe = action == photosToCheckMe
                Task { @MainActor in NotifyPhotosToCheckAnswer.answer(isMe ? .me : .notMe, photo: photo) }
            }
        } else if category == joeyTimerDoneCategory {
            // "1 more minute", "5 more minutes" or "Start again" on a finished Joey timer
            // (Services/JoeyTimerDoneButtons.swift); a click on the banner opens Today.
            let info = JoeyTimerDoneButtons.read(response.notification.request.content.userInfo)
            let label = info.label
            let length = info.length
            Task { @MainActor in JoeyTimerDoneButtons.handle(action: action, label: label, length: length) }
        } else if category == joeyTimerPausedCategory {
            // "Pasta is still paused" (Services/JoeyTimerPause.swift): Resume, Cancel, or a click opens Today.
            let id = response.notification.request.content.userInfo["id"] as? String ?? ""
            Task { @MainActor in JoeyTimerPause.handleNudge(action: action, id: id) }
        } else if category == photosToCheckUndoCategory {
            // "Marked … · Undo" after answering from the notification (TapIn/NotifyPhotosToCheckUndo.swift):
            // Undo puts the photo back to no answer; a click on the banner opens Visitor history.
            if action == photosToCheckUndo {
                let photo = NotifyPhotosToCheckUndo.photoName(response.notification.request.content.userInfo)
                Task { @MainActor in NotifyPhotosToCheckUndo.shared.undo(photo: photo) }
            } else if action == UNNotificationDefaultActionIdentifier {
                Task { @MainActor in NotifyPhotosToCheck.shared.open() }
            }
        }
        completionHandler()
    }
}

// MARK: - Habits screen

/// "Evening nudge" at the foot of the Habits screen: the switch, the time and the options.
struct HabitNudgePanel: View {
    @ObservedObject private var nudge = HabitNudge.shared
    @EnvironmentObject var store: AppStore

    var body: some View {
        Panel("Evening nudge") {
            Toggle("Evening nudge", isOn: $nudge.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("A Mac notification in the evening when habits are still to do")
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "bell.badge.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(nudge.isOn ? nudge.nextDescription() : "Off: no evening notification")
                            .font(.body.weight(.semibold))
                        Text("One Mac notification in the evening listing the habits you haven't ticked yet. Nothing comes on days they're all done. Click it to open Habits, or press Later.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button {
                        nudge.tryIt()
                    } label: {
                        Label("Try it", systemImage: "bell")
                    }
                    .help("Show the nudge now, as it would look with today's habits")
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        DatePicker("Nudge at", selection: Binding(get: { nudge.nudgeTimeOfDay }, set: { nudge.nudgeTimeOfDay = $0 }),
                                   displayedComponents: .hourAndMinute)
                            .fixedSize()
                        Spacer(minLength: 8)
                        Picker("Later waits", selection: $nudge.laterMinutes) {
                            ForEach(HabitNudge.laterChoices, id: \.self) { m in
                                Text(FocusGoal.text(m)).tag(m)
                            }
                        }
                        .fixedSize()
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12, alignment: .leading)],
                              alignment: .leading, spacing: 8) {
                        Toggle("Name the habits", isOn: $nudge.names)
                        Toggle("Play a sound", isOn: $nudge.sound)
                        Toggle("Wait until I'm home (Tap In)", isOn: $nudge.waitForHome)
                            .help("While Tap In has you away, the nudge waits and comes when you tap back in (until midnight)")
                    }
                }
                .disabled(!nudge.isOn)
                .opacity(nudge.isOn ? 1 : 0.55)

                let todo = nudge.left()
                VStack(alignment: .leading, spacing: 4) {
                    Text("PREVIEW, RIGHT NOW")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    let words = nudge.message(for: todo)
                    Label(words.title, systemImage: todo.isEmpty ? "checkmark.circle.fill" : "bell.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(todo.isEmpty ? Theme.good : Color.primary)
                    Text(todo.isEmpty ? "No nudge would be sent: nothing is left today." : words.body)
                        .font(.callout)
                        .foregroundStyle(todo.isEmpty ? Color.secondary : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))

                Text(nudge.last ?? "If the Mac is asleep at nudge time it comes when it wakes, until midnight. Settings stay on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

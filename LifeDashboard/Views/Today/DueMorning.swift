import SwiftUI
import AppKit
import Combine
import UserNotifications

// MARK: - A "Due today" notification in the morning

/// The notification category for the morning "Due today" notification, so the delegate can tell it apart.
let dueMorningCategory = "due.morning"
let dueMorningTick = "due.morning.tick"
let dueMorningTomorrow = "due.morning.tomorrow"

/// Due today in the morning (daily feature, 29 Nov, the next step on from "Due today" on the welcome
/// screen, Today and the menu bar): one quiet Mac notification at a time you pick, saying how many
/// things are due today and overdue and naming the first few ("4 due today, 1 overdue" /
/// "Call the dentist (overdue), Finish essay, Buy milk, …"). Its Options menu has two buttons for the
/// top line (overdue first, then by time): "Tick off …" and "… tomorrow", which tick it in Tasks or
/// Reminders, or move its due date to tomorrow (keeping a reminder's time). After a button, the
/// notification is replaced, without a sound, by the next one on the list, so you can work down it
/// from Notification Centre. Clicking the notification opens the Today screen.
///
/// At most once a day; nothing comes when nothing is due. If the Mac is asleep at that time it comes
/// when it wakes (until 6 pm). With "Wait until I'm home" on it holds off while Tap In has you away
/// and comes when you tap back in (Tap In is only read). It uses its own copy of the "Due today" list
/// (WelcomeDue.onNotification in TapIn/WelcomeDue.swift) with its own switches. Reminders are only read
/// when Life Dashboard already has Reminders access; this never asks for it. Off at first.
/// Mac-only settings in UserDefaults (dueMorning.*), switches in Settings, General, "Due today".
/// Tasks sync as usual, Reminders change through EventKit; nothing new is sent anywhere.
@MainActor
final class DueMorning: ObservableObject {
    static let shared = DueMorning()

    nonisolated static let onKey = "dueMorning.on"
    nonisolated static let remindersKey = "dueMorning.reminders"
    nonisolated static let tasksKey = "dueMorning.tasks"
    /// The top line's name, for the buttons' titles (read by the nonisolated category below).
    nonisolated private static let firstTitleKey = "dueMorning.firstTitle"

    private enum K {
        static let minutes = "dueMorning.minutes"
        static let sound = "dueMorning.sound"
        static let waitForHome = "dueMorning.waitForHome"
        static let sentDay = "dueMorning.sentDay"
        static let last = "dueMorning.last"
    }

    /// After this time a missed morning notification isn't sent any more (unless the time picked is later).
    private static let cutoffMinutes = 18 * 60

    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: Self.onKey); if isOn { prepare() } } }
    /// When to send it, in minutes after midnight (8:00 = 480).
    @Published var minutes: Int { didSet { defaults.set(minutes, forKey: K.minutes) } }
    /// Quiet at first: no sound unless this is on.
    @Published var sound: Bool { didSet { defaults.set(sound, forKey: K.sound) } }
    /// Hold it while Tap In has you away, and send it when you tap back in.
    @Published var waitForHome: Bool { didSet { defaults.set(waitForHome, forKey: K.waitForHome) } }
    /// What happened last time, for the settings line.
    @Published private(set) var last: String?

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var watching: AnyCancellable?
    private var sending = false

    /// The list this notification reads and changes.
    private var model: WelcomeDue { WelcomeDue.onNotification }

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            Self.onKey: false, Self.remindersKey: true, Self.tasksKey: true,
            K.minutes: 8 * 60, K.sound: false, K.waitForHome: false,
        ])
        isOn = d.bool(forKey: Self.onKey)
        minutes = max(0, min(24 * 60 - 1, d.integer(forKey: K.minutes)))
        sound = d.bool(forKey: K.sound)
        waitForHome = d.bool(forKey: K.waitForHome)
        last = d.string(forKey: K.last)
        if isOn { prepare() }

        let ticker = Timer(timeInterval: 60, repeats: true) { _ in
            Task { @MainActor in DueMorning.shared.check() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
        // Catches up after the Mac wakes, if the time passed while it slept.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(25))
                DueMorning.shared.check()
            }
        }
        // Coming home: a held notification goes out a little after the welcome screen (Tap In is only read).
        watching = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .filter { $0 == .home }
            .sink { _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(40))
                    DueMorning.shared.check()
                }
            }
    }

    /// Registers the buttons and asks for permission to show notifications.
    private func prepare() {
        Task {
            await Self.registerCategory()
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }

    // MARK: When

    private func sendTime(on day: Date) -> Date? {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
    }

    var timeOfDay: Date {
        get { sendTime(on: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            minutes = (parts.hour ?? 8) * 60 + (parts.minute ?? 0)
        }
    }

    private var isAway: Bool { TapIn.shared.isOn && TapIn.shared.state == .away }

    /// Once a minute: sends today's notification when it's time and it hasn't gone yet.
    func check(now: Date = Date()) {
        guard isOn, !sending else { return }
        let today = Day.key(now)
        guard defaults.string(forKey: K.sentDay) != today else { return }
        guard let time = sendTime(on: now), now >= time else { return }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        guard nowMinutes < max(Self.cutoffMinutes, minutes + 60) else { return }
        if waitForHome && isAway { return }
        defaults.set(today, forKey: K.sentDay)
        sending = true
        Task { @MainActor in
            defer { self.sending = false }
            let left = await self.gather()
            guard !left.isEmpty else {
                self.note("Nothing was due this morning (\(now.formatted(date: .omitted, time: .shortened))), so no notification.")
                return
            }
            self.post(left, quiet: !self.sound, lead: nil)
            self.note("Last sent: \(now.formatted(date: .omitted, time: .shortened)) today, \(self.headline(left)).")
        }
    }

    /// "Try it": sends it now with what's due right now, without counting as today's.
    func tryIt() {
        Task { @MainActor in
            let left = await self.gather()
            guard !left.isEmpty else {
                self.note("Nothing is due today or overdue right now, so there's nothing to send.")
                return
            }
            self.post(left, quiet: !self.sound, lead: nil)
            self.note("Sent a test at \(Date().formatted(date: .omitted, time: .shortened)).")
        }
    }

    /// One line for the settings: when it comes next.
    func nextDescription(now: Date = Date()) -> String {
        let time = sendTime(on: now)?.formatted(date: .omitted, time: .shortened) ?? ""
        if defaults.string(forKey: K.sentDay) == Day.key(now) || (sendTime(on: now).map { $0 <= now } ?? false) {
            if defaults.string(forKey: K.sentDay) != Day.key(now) {
                return waitForHome && isAway ? "Waiting until you're home" : "Any moment now"
            }
            return "Next: tomorrow at \(time)"
        }
        return "Next: today at \(time)"
    }

    // MARK: The list

    /// Reads Reminders afresh (when allowed), then everything due today and overdue, still to do.
    private func gather() async -> [WelcomeDue.Item] {
        let store = RemindersStore.shared
        if model.withReminders, store.access == .granted { await store.load() }
        model.refresh()
        return model.items.filter { model.changes[$0.id] == nil }
    }

    /// "4 due today, 1 overdue", "1 overdue" or "3 due today".
    func headline(_ left: [WelcomeDue.Item]) -> String {
        let count = max(left.count, model.leftCount)
        let late = left.filter(\.overdue).count
        if late == count { return "\(count) overdue" }
        return "\(count) due today" + (late > 0 ? ", \(late) overdue" : "")
    }

    /// The first three by name, then "…" when there are more.
    func body(_ left: [WelcomeDue.Item]) -> String {
        let names = left.prefix(3).map { $0.title + ($0.overdue ? " (overdue)" : "") }
        return names.joined(separator: ", ") + (max(left.count, model.leftCount) > 3 ? ", …" : "")
    }

    /// A name short enough for a button.
    nonisolated private static func short(_ title: String) -> String {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.count > 26 ? String(clean.prefix(25)) + "…" : clean
    }

    private func post(_ left: [WelcomeDue.Item], quiet: Bool, lead: String?) {
        guard let first = left.first else { return }
        defaults.set(Self.short(first.title), forKey: Self.firstTitleKey)
        let content = UNMutableNotificationContent()
        content.title = headline(left)
        content.body = (lead.map { $0 + " " } ?? "") + body(left)
        content.categoryIdentifier = dueMorningCategory
        content.userInfo = ["item": first.id]
        if !quiet { content.sound = .default }
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
                await MainActor.run { DueMorning.shared.note("Couldn't show it: notifications for Life Dashboard are turned off in System Settings, Notifications.") }
                return
            }
            // The buttons name the top line, so they're registered again before each one.
            await Self.registerCategory()
            try? await center.add(UNNotificationRequest(identifier: "due.morning", content: content, trigger: nil))
        }
    }

    // MARK: The buttons

    /// "Tick off …" and "… tomorrow", named after the top line of the last notification.
    nonisolated static var category: UNNotificationCategory {
        let name = UserDefaults.standard.string(forKey: firstTitleKey) ?? ""
        let tick = UNNotificationAction(identifier: dueMorningTick, title: name.isEmpty ? "Tick off the first one" : "Tick off “\(name)”", options: [])
        let later = UNNotificationAction(identifier: dueMorningTomorrow, title: name.isEmpty ? "First one tomorrow" : "“\(name)” tomorrow", options: [])
        return UNNotificationCategory(identifier: dueMorningCategory, actions: [tick, later], intentIdentifiers: [], options: [])
    }

    /// Adds this category to whatever's registered, without replacing the others.
    nonisolated static func registerCategory() async {
        let center = UNUserNotificationCenter.current()
        var all = await center.notificationCategories().filter { $0.identifier != dueMorningCategory }
        all.insert(category)
        center.setNotificationCategories(all)
    }

    /// Reads the line a notification is about, for the notification delegate.
    nonisolated static func itemID(_ userInfo: [AnyHashable: Any]) -> String? {
        userInfo["item"] as? String
    }

    /// A click opens Today; the buttons tick the top line off or move it to tomorrow, then the next one
    /// comes up quietly in its place.
    func handle(action: String, itemID: String?) async {
        if action == UNNotificationDefaultActionIdentifier {
            Router.shared.pane = .today
            TapIn.openMainWindow()
            return
        }
        guard action == dueMorningTick || action == dueMorningTomorrow, let itemID else { return }
        let store = RemindersStore.shared
        if model.withReminders, store.access == .granted { await store.load() }
        model.reload()
        guard let item = model.items.first(where: { $0.id == itemID }), model.changes[item.id] == nil else {
            note("That one was already ticked or moved somewhere else.")
            return
        }
        let ticking = action == dueMorningTick
        if ticking { model.toggle(item) } else { model.moveToTomorrow(item) }
        guard model.changes[item.id] != nil else {
            note("Couldn't change “\(item.title)” from the notification. Try it on the Today screen.")
            return
        }
        let done = ticking ? "Ticked off \(item.title)." : "Moved \(item.title) to tomorrow."
        note("From the notification at \(Date().formatted(date: .omitted, time: .shortened)): \(done)")
        let left = model.items.filter { model.changes[$0.id] == nil }
        if !left.isEmpty {
            post(left, quiet: true, lead: done)
        } else {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["due.morning"])
        }
    }

    fileprivate func note(_ text: String) {
        last = text
        defaults.set(text, forKey: K.last)
    }
}

// MARK: - Switches (Settings, General, "Due today")

struct DueMorningSettings: View {
    @ObservedObject private var morning = DueMorning.shared
    @AppStorage(DueMorning.remindersKey) private var reminders = true
    @AppStorage(DueMorning.tasksKey) private var tasks = true

    var body: some View {
        Group {
            Toggle("Morning notification: what's due today, with Tick and Tomorrow buttons on it", isOn: $morning.isOn)
                .help("One quiet notification a day saying how many are due and overdue, naming the first few. Its Options menu ticks the top one off or moves it to tomorrow, then shows the next one.")
            if morning.isOn {
                HStack(spacing: 12) {
                    DatePicker("Send at", selection: Binding(get: { morning.timeOfDay }, set: { morning.timeOfDay = $0 }),
                               displayedComponents: .hourAndMinute)
                        .fixedSize()
                    Spacer(minLength: 8)
                    Button {
                        morning.tryIt()
                    } label: {
                        Label("Try it", systemImage: "bell")
                    }
                    .help("Send it now with what's due right now")
                }
                .padding(.leading, 20)
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Include Apple Reminders", isOn: $reminders)
                        .help("Needs Reminders allowed for Life Dashboard (on the Reminders screen); this never asks for it.")
                    Toggle("Include tasks from the Tasks screen", isOn: $tasks)
                    Toggle("Play a sound", isOn: $morning.sound)
                    Toggle("Wait until I'm home (Tap In)", isOn: $morning.waitForHome)
                        .help("While Tap In has you away, it waits and comes when you tap back in (until 6 pm).")
                }
                .padding(.leading, 20)
                Text("\(morning.nextDescription()). \(morning.last ?? "Nothing comes when nothing is due; if the Mac is asleep it comes when it wakes, until 6 pm.")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

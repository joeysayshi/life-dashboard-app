import SwiftUI
import Combine

// MARK: - "Tomorrow" on the lock screen in the evening

/// "Tomorrow" on the lock screen (daily feature, 30 Nov, the lock's twin of the welcome screen's and
/// the Today screen's evening Tomorrow line): while you're Away, from 6 pm (or the hour you pick), a
/// small line sits under the "Due today" count: "Tomorrow · First event at 9:00 am, then 2 more · 3 due".
/// So a glance at the desk in the evening shows tomorrow before you tap back in.
///
/// Off at first. Anyone at the desk can see the lock screen, so only times and counts show unless
/// "Show the event's name" is turned on ("Tomorrow · Dentist at 9:00 am · 3 due"). Nothing can be
/// clicked or changed from the lock; it only reads. This is looks only: it never touches the lock,
/// the password check or any other part of Tap In.
///
/// It reads tasks from AppStore.shared, reminders from RemindersStore and events from CalendarService,
/// and reminders and events only when Life Dashboard already has access (the lock never asks). Read
/// again when the lock goes up, once a minute for the hour and every five minutes for the list.
/// Nothing is stored or sent anywhere.
/// Switches on the Tap In screen, "Due today on the lock screen", and in Settings, General, "Due today":
/// UserDefaults lock.tomorrow (off), lock.tomorrow.from (hour, 18), lock.tomorrow.calendar (on),
/// lock.tomorrow.reminders (on), lock.tomorrow.tasks (on), lock.tomorrow.names (off),
/// lock.tomorrow.clear (on: "nothing on yet" when tomorrow is clear).
@MainActor
final class LockTomorrow: ObservableObject {
    static let shared = LockTomorrow()

    nonisolated static let key = "lock.tomorrow"
    nonisolated static let hourKey = "lock.tomorrow.from"
    nonisolated static let calendarKey = "lock.tomorrow.calendar"
    nonisolated static let remindersKey = "lock.tomorrow.reminders"
    nonisolated static let tasksKey = "lock.tomorrow.tasks"
    nonisolated static let namesKey = "lock.tomorrow.names"
    nonisolated static let clearKey = "lock.tomorrow.clear"

    /// How often the list is read again while the lock is up (the hour is checked every minute).
    static let refreshEvery: TimeInterval = 5 * 60

    private static var defaults: UserDefaults { .standard }
    static var isOn: Bool { defaults.object(forKey: key) as? Bool ?? false }
    static var fromHour: Int { defaults.object(forKey: hourKey) as? Int ?? 18 }
    static var withCalendar: Bool { defaults.object(forKey: calendarKey) as? Bool ?? true }
    static var withReminders: Bool { defaults.object(forKey: remindersKey) as? Bool ?? true }
    static var withTasks: Bool { defaults.object(forKey: tasksKey) as? Bool ?? true }

    /// Tomorrow's events (timed first, then all-day), empty without Calendar access.
    @Published private(set) var events: [AgendaEvent] = []
    /// Whether it's past the chosen hour.
    @Published private(set) var evening = false
    /// Bumped after Reminders loads, so the line reads the list again.
    @Published private(set) var version = 0
    /// When the list was last read, so the minute check only reloads every five minutes.
    private var readAt = Date.distantPast
    /// The once-a-minute check, started the first time the lock goes up.
    private var timer: Timer?

    private init() {}

    /// Called when the lock goes up (and when the switch is turned on): reads everything again.
    /// The minute timer lives here rather than on the line, because the line is empty before
    /// the hour and an empty view never gets its timer.
    func refresh() {
        readAt = .distantPast
        check()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in LockTomorrow.shared.check() }
        }
    }

    /// Called once a minute: the hour every time, the events and reminders every five minutes.
    func check() {
        let now = Date()
        let isEvening = MenuBarTomorrow.isShowing(now: now, fromHour: LockTomorrow.fromHour)
        if evening != isEvening { evening = isEvening }
        guard LockTomorrow.isOn, isEvening else {
            if !events.isEmpty { events = [] }
            return
        }
        // Only reads again while the lock is up (TapIn's state is read, never changed).
        guard TapIn.shared.state == .away else { return }
        guard now.timeIntervalSince(readAt) >= LockTomorrow.refreshEvery - 1 else { return }
        readAt = now
        let fresh = LockTomorrow.withCalendar ? WelcomeTomorrow.tomorrowEvents(now: now) : []
        if fresh != events { events = fresh }
        loadReminders()
    }

    /// For the preview on the Tap In screen, which shows the line at any hour.
    func readForPreview() {
        let fresh = (LockTomorrow.isOn && LockTomorrow.withCalendar) ? WelcomeTomorrow.tomorrowEvents(now: Date()) : []
        if fresh != events { events = fresh }
    }

    /// Asks Reminders for its latest, only when access is already allowed; the lock never asks.
    private func loadReminders() {
        guard LockTomorrow.withReminders else { return }
        let store = RemindersStore.shared
        guard store.access == .granted else { return }
        Task { @MainActor in
            await store.load()
            self.version += 1
        }
    }

    /// Open tasks and reminders due tomorrow, following the switches.
    func items() -> [MenuBarTomorrow.Item] {
        let reminders = RemindersStore.shared
        return MenuBarTomorrow.items(tasks: AppStore.shared.data.tasks,
                                     reminders: reminders.access == .granted ? reminders.pending : [],
                                     withTasks: LockTomorrow.withTasks,
                                     withReminders: LockTomorrow.withReminders)
    }

    /// "First event at 9:00 am, then 2 more" or "An all-day event" when names are hidden;
    /// "Dentist at 9:00 am, then 2 more" when they're shown.
    static func eventWords(_ events: [AgendaEvent], names: Bool) -> String? {
        if names { return WelcomeTomorrow.eventWords(events) }
        guard let first = events.first else { return nil }
        var text = first.isAllDay ? "An all-day event"
            : "First event at \(first.start.formatted(date: .omitted, time: .shortened))"
        let more = events.count - 1
        if more > 0 { text += ", then \(more) more" }
        return text
    }
}

/// The line under the lock screen's "Due today" count. Shows nothing when it's switched off or
/// before the chosen hour.
struct LockTomorrowLine: View {
    /// The lock's text colour (white on the dark lock, near-black on the light one).
    let ink: Color
    /// The Tap In screen's preview shows it at any hour.
    var preview = false

    @ObservedObject private var model = LockTomorrow.shared
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var reminders = RemindersStore.shared
    @AppStorage(LockTomorrow.key) private var isOn = false
    @AppStorage(LockTomorrow.namesKey) private var showNames = false
    @AppStorage(LockTomorrow.clearKey) private var showClear = true

    var body: some View {
        let _ = (store.data.tasks.count, reminders.pending.count, model.version)
        let list = model.items()
        let eventText = LockTomorrow.eventWords(model.events, names: showNames)
        Group {
            if isOn && (model.evening || preview) {
                if eventText != nil || !list.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "sunrise")
                            .foregroundStyle(ink.opacity(0.7))
                        Text("Tomorrow")
                            .fontWeight(.semibold)
                        if let eventText, let first = model.events.first {
                            dot
                            if showNames {
                                Circle()
                                    .fill(first.color)
                                    .frame(width: 7, height: 7)
                            }
                            Text(eventText)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        if !list.isEmpty {
                            dot
                            Text("\(list.count) due")
                                .monospacedDigit()
                                .contentTransition(.numericText())
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(ink.opacity(0.75))
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(ink.opacity(0.06)))
                    .accessibilityElement(children: .combine)
                    .transition(.opacity)
                } else if showClear {
                    Label("Tomorrow · nothing on yet", systemImage: "sunrise")
                        .font(.callout)
                        .foregroundStyle(ink.opacity(0.5))
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: list.count)
        .animation(.easeInOut(duration: 0.25), value: model.evening)
        .onAppear { start() }
        .onChange(of: isOn) { _, _ in start() }
    }

    private func start() {
        guard isOn else { return }
        if preview { model.readForPreview() } else { model.refresh() }
    }

    private var dot: some View {
        Text("·").foregroundStyle(ink.opacity(0.4))
    }
}

/// The switches, used on the Tap In screen's "Due today on the lock screen" panel and in Settings,
/// General, "Due today".
struct LockTomorrowSettings: View {
    @AppStorage(LockTomorrow.key) private var isOn = false
    @AppStorage(LockTomorrow.hourKey) private var fromHour = 18
    @AppStorage(LockTomorrow.calendarKey) private var calendar = true
    @AppStorage(LockTomorrow.remindersKey) private var reminders = true
    @AppStorage(LockTomorrow.tasksKey) private var tasks = true
    @AppStorage(LockTomorrow.namesKey) private var names = false
    @AppStorage(LockTomorrow.clearKey) private var clear = true

    var body: some View {
        Group {
            Toggle("Tomorrow on the lock screen: in the evening, tomorrow's first event and how many are due", isOn: $isOn)
                .help("A small \u{201C}Tomorrow\u{201D} line under the lock screen's clock from the hour you pick. Only reads; nothing can be changed from the lock.")
            if isOn {
                Picker("Show it from", selection: $fromHour) {
                    ForEach(15..<24, id: \.self) { hour in
                        Text(MenuBarTomorrow.hourLabel(hour)).tag(hour)
                    }
                }
                .fixedSize()
                Toggle("Tomorrow's first calendar event", isOn: $calendar)
                    .help("Needs Calendar allowed for Life Dashboard; the lock never asks for it.")
                Toggle("Include Apple Reminders", isOn: $reminders)
                    .help("Needs Reminders allowed for Life Dashboard (on the Reminders screen); the lock never asks for it.")
                Toggle("Include tasks from the Tasks screen", isOn: $tasks)
                Toggle("Show the event's name too", isOn: $names)
                    .help("Off at first, because anyone at your desk can see the lock screen. Without it, only the time shows.")
                Toggle("Say \u{201C}nothing on yet\u{201D} when tomorrow is clear", isOn: $clear)
            }
            Text("Times and counts only unless you turn on the name. Reads Calendar, Tasks and Reminders on this Mac; nothing goes online, and the lock works exactly as before.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: calendar) { _, _ in LockTomorrow.shared.refresh() }
        .onChange(of: reminders) { _, _ in LockTomorrow.shared.refresh() }
        .onChange(of: fromHour) { _, _ in LockTomorrow.shared.refresh() }
    }
}

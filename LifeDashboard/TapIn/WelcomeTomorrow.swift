import SwiftUI

// MARK: - "Tomorrow" on the welcome screen in the evening

/// A small "Tomorrow" line on the welcome screen, under "Due today" (daily feature, 30 Nov, the
/// on-screen twin of Joey saying what's on tomorrow when you tap in in the evening): from 6 pm
/// (or the hour you pick) it shows tomorrow's first calendar event and how many tasks and reminders
/// are due tomorrow, with the first names:
/// "Tomorrow  ·  Dentist at 9:00 am, then 2 more  ·  3 due: Call the dentist, Buy milk and 1 more".
/// Click the event to open the Calendar screen, the rest to open Tasks (or Reminders); hover for
/// the whole list. Shows nothing before the hour, or when tomorrow has nothing on it.
///
/// It only reads: tasks from AppStore.shared, reminders from RemindersStore and events from
/// CalendarService, and reminders and events only when Life Dashboard already has access (the
/// welcome screen never asks). Nothing is changed, stored or sent anywhere.
/// Switches on the Tap In screen, "Customise the welcome screen", under "Today's habits", just
/// below Due today's: UserDefaults welcome.tomorrow (on), welcome.tomorrow.from (hour, 18),
/// welcome.tomorrow.calendar (on), welcome.tomorrow.reminders (on) and welcome.tomorrow.tasks (on).
@MainActor
final class WelcomeTomorrow: ObservableObject {
    static let shared = WelcomeTomorrow()

    nonisolated static let key = "welcome.tomorrow"
    nonisolated static let hourKey = "welcome.tomorrow.from"
    nonisolated static let calendarKey = "welcome.tomorrow.calendar"
    nonisolated static let remindersKey = "welcome.tomorrow.reminders"
    nonisolated static let tasksKey = "welcome.tomorrow.tasks"

    /// How many names the line shows before "and 2 more", so it stays on one line.
    static let shownNames = 2

    private static var defaults: UserDefaults { .standard }
    static var isOn: Bool { defaults.object(forKey: key) as? Bool ?? true }
    static var fromHour: Int { defaults.object(forKey: hourKey) as? Int ?? 18 }
    static var withCalendar: Bool { defaults.object(forKey: calendarKey) as? Bool ?? true }
    static var withReminders: Bool { defaults.object(forKey: remindersKey) as? Bool ?? true }
    static var withTasks: Bool { defaults.object(forKey: tasksKey) as? Bool ?? true }

    /// Tomorrow's events (all-day ones included), read when the welcome screen opens and once a minute after.
    @Published private(set) var events: [AgendaEvent] = []
    /// Whether it's past the chosen hour, checked once a minute so the line turns up at 6 pm by itself.
    @Published private(set) var evening = false
    /// Bumped after Reminders loads, so the welcome screen reads the list again.
    @Published private(set) var version = 0

    private var timer: Timer?

    private init() {}

    /// Called each time the welcome screen opens.
    func refresh() {
        check()
        loadReminders()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in WelcomeTomorrow.shared.check() }
        }
    }

    /// Reads the hour and tomorrow's events again.
    private func check() {
        let now = Date()
        let isEvening = Day.calendar.component(.hour, from: now) >= WelcomeTomorrow.fromHour
        if evening != isEvening { evening = isEvening }
        let fresh = (WelcomeTomorrow.isOn && isEvening && WelcomeTomorrow.withCalendar)
            ? WelcomeTomorrow.tomorrowEvents(now: now) : []
        if fresh != events { events = fresh }
    }

    /// Asks Reminders for its latest when "Due today" isn't already doing it as the welcome opens.
    private func loadReminders() {
        guard WelcomeTomorrow.isOn, WelcomeTomorrow.withReminders, evening else { return }
        let store = RemindersStore.shared
        // Only when Reminders access is already allowed; the welcome screen never asks for it.
        guard store.access == .granted else { return }
        guard !(WelcomeDue.isOn && WelcomeDue.includesReminders) else { return }
        Task { @MainActor in
            await store.load()
            self.version += 1
        }
    }

    /// Tomorrow's events: timed ones by start time, then all-day ones. Empty without Calendar access.
    static func tomorrowEvents(now: Date) -> [AgendaEvent] {
        guard CalendarService.shared.eventAccess == .granted else { return [] }
        let day = Day.adding(1, to: Day.start(now))
        let next = Day.adding(1, to: day)
        let found = CalendarService.shared.upcoming(days: 2).filter { event in
            event.isAllDay ? (event.start < next && event.end > day) : (event.start >= day && event.start < next)
        }
        return found.sorted { a, b in
            if a.isAllDay != b.isAllDay { return !a.isAllDay }
            return a.start < b.start
        }
    }

    /// Open tasks and reminders due tomorrow, following the switches (same order as the menu bar's line).
    func items() -> [MenuBarTomorrow.Item] {
        let reminders = RemindersStore.shared
        return MenuBarTomorrow.items(tasks: AppStore.shared.data.tasks,
                                     reminders: reminders.access == .granted ? reminders.pending : [],
                                     withTasks: WelcomeTomorrow.withTasks,
                                     withReminders: WelcomeTomorrow.withReminders)
    }

    /// True when the line has something to show right now. With the "+" for planning tomorrow on
    /// (TapIn/WelcomeTomorrowPlan.swift) it shows every evening, so there's somewhere to plan from.
    func shows() -> Bool {
        WelcomeTomorrow.isOn && evening && (!events.isEmpty || !items().isEmpty || WelcomeTomorrowPlan.isOn)
    }

    /// "Dentist at 9:00 am, then 2 more" or "Mum's birthday, all day".
    static func eventWords(_ events: [AgendaEvent]) -> String? {
        guard let first = events.first else { return nil }
        var text = first.isAllDay ? "\(first.title), all day"
            : "\(first.title) at \(first.start.formatted(date: .omitted, time: .shortened))"
        let more = events.count - 1
        if more > 0 { text += ", then \(more) more" }
        return text
    }
}

// MARK: - The line

/// The line under "Due today". Shows nothing when WelcomeTomorrow.shows() is false.
struct WelcomeTomorrowRow: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var model = WelcomeTomorrow.shared
    @ObservedObject private var reminders = RemindersStore.shared
    @State private var hovering = false
    // Planning tomorrow from here: the "+" and its box (TapIn/WelcomeTomorrowPlan.swift).
    @AppStorage(WelcomeTomorrowPlan.addKey) private var canAdd = true
    @State private var isAdding = false
    @State private var pulse = false
    /// Closes the welcome screen (used when a click opens a screen).
    let close: () -> Void

    var body: some View {
        let _ = (store.data.tasks.count, reminders.pending.count, model.version)
        let list = model.items()
        let eventText = WelcomeTomorrow.eventWords(model.events)
        // With the "+" on, the line shows in the evening even when tomorrow is clear.
        if WelcomeTomorrow.isOn && model.evening && (eventText != nil || !list.isEmpty || canAdd || isAdding) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "sunrise")
                        .font(.callout)
                        .foregroundStyle(Theme.accent)
                    Text("Tomorrow")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let eventText, let first = model.events.first {
                        dot
                        HStack(spacing: 6) {
                            Circle()
                                .fill(first.color)
                                .frame(width: 7, height: 7)
                            Text(eventText)
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { open(.calendar) }
                        .help(eventsHelp)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("Tomorrow's first event: \(eventText)")
                    }
                    if !list.isEmpty {
                        dot
                        HStack(spacing: 6) {
                            Text("\(list.count) due")
                                .font(.callout.weight(.medium))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(pulse ? Theme.accent : Color.primary)
                                .scaleEffect(pulse ? 1.12 : 1, anchor: .leading)
                            Text(WelcomeCaptureTomorrow.names(list.map(\.title), shown: WelcomeTomorrow.shownNames))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { open(target(list)) }
                        .help(dueHelp(list))
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("\(list.count) due tomorrow: " + list.map(\.title).joined(separator: ", "))
                    }
                    if eventText == nil && list.isEmpty {
                        dot
                        Text("nothing yet")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .help(canAdd ? "Nothing on tomorrow yet. Click + to add something." : "Nothing on tomorrow yet.")
                    }
                    Spacer(minLength: 0)
                    if canAdd {
                        TodayTomorrowPlusButton(isAdding: $isAdding)
                    }
                }
                if isAdding && canAdd {
                    WelcomeTomorrowAddBox(isAdding: $isAdding)
                        .transition(.opacity)
                }
            }
            // The count gives a small pulse when something joins it from the box.
            .onChange(of: list.count) { old, new in
                guard new > old, isAdding else { return }
                withAnimation(.spring(duration: 0.3)) { pulse = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(700))
                    withAnimation(.easeOut(duration: 0.3)) { pulse = false }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.08 : 0.04))
            )
            .onHover { inside in
                withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
            }
            .contextMenu {
                if canAdd {
                    Button("Add something for tomorrow") {
                        withAnimation(.easeOut(duration: 0.2)) { isAdding = true }
                    }
                    Divider()
                }
                Button("Open Calendar") { open(.calendar) }
                Button("Open Tasks") { open(.tasks) }
                Button("Open Reminders") { open(.reminders) }
                Divider()
                Button("Hide Tomorrow on the welcome screen") {
                    UserDefaults.standard.set(false, forKey: WelcomeTomorrow.key)
                    model.objectWillChange.send()
                }
            }
            .transition(.opacity)
        }
    }

    private var dot: some View {
        Text("·")
            .font(.callout)
            .foregroundStyle(.tertiary)
    }

    /// Opens a screen in the main window and closes the welcome.
    private func open(_ pane: Pane) {
        Router.shared.pane = pane
        close()
        TapIn.openMainWindow()
    }

    /// Tasks when anything on the list is a task, otherwise Reminders.
    private func target(_ list: [MenuBarTomorrow.Item]) -> Pane {
        list.contains(where: { !$0.isReminder }) ? .tasks : .reminders
    }

    /// Every event tomorrow, for the tooltip.
    private var eventsHelp: String {
        let lines = model.events.map { event in
            event.isAllDay ? "\(event.title), all day"
                : "\(event.start.formatted(date: .omitted, time: .shortened))  \(event.title)"
        }
        return "On the calendar tomorrow:\n" + lines.joined(separator: "\n") + "\n\nClick to open Calendar."
    }

    /// Every name due tomorrow, with a reminder's time, for the tooltip.
    private func dueHelp(_ list: [MenuBarTomorrow.Item]) -> String {
        let lines = list.map { item -> String in
            if let time = item.time { return "\(item.title), \(time.formatted(date: .omitted, time: .shortened))" }
            return item.title
        }
        return "Due tomorrow:\n" + lines.joined(separator: "\n") + "\n\nClick to open " + (target(list) == .tasks ? "Tasks." : "Reminders.")
    }
}

// MARK: - Switches

/// The "Tomorrow" switches inside "Customise the welcome screen", under Due today's.
struct WelcomeTomorrowSettings: View {
    @AppStorage(WelcomeTomorrow.key) private var isOn = true
    @AppStorage(WelcomeTomorrow.hourKey) private var fromHour = 18
    @AppStorage(WelcomeTomorrow.calendarKey) private var calendar = true
    @AppStorage(WelcomeTomorrow.remindersKey) private var reminders = true
    @AppStorage(WelcomeTomorrow.tasksKey) private var tasks = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                Label("In the evening, show tomorrow's first event and what's due", systemImage: "sunrise")
            }
            .help("A small \u{201C}Tomorrow · Dentist at 9:00 am · 3 due: Call the dentist, Buy milk and 1 more\u{201D} line under Due today. Click it to open Calendar or Tasks; hover for the whole list.")
            if isOn {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Show it from", selection: $fromHour) {
                        ForEach(12...23, id: \.self) { hour in
                            Text(MenuBarTomorrow.hourLabel(hour)).tag(hour)
                        }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    Toggle(isOn: $calendar) {
                        Label("Tomorrow's first calendar event", systemImage: "calendar")
                    }
                    .help("Needs Calendar allowed for Life Dashboard (Today screen or Settings); the welcome screen never asks for it.")
                    Toggle(isOn: $reminders) {
                        Label("Include Apple Reminders", systemImage: "list.bullet.rectangle")
                    }
                    .help("Needs Reminders allowed for Life Dashboard (on the Reminders screen); the welcome screen never asks for it.")
                    Toggle(isOn: $tasks) {
                        Label("Include tasks from the Tasks screen", systemImage: "checklist")
                    }
                    // The "+" box for planning tomorrow from here (TapIn/WelcomeTomorrowPlan.swift).
                    WelcomeTomorrowPlanSettings()
                }
                .padding(.leading, 22)
            }
        }
        .onChange(of: isOn) { _, _ in WelcomeTomorrow.shared.refresh() }
        .onChange(of: fromHour) { _, _ in WelcomeTomorrow.shared.refresh() }
        .onChange(of: calendar) { _, _ in WelcomeTomorrow.shared.refresh() }
        .onChange(of: reminders) { _, _ in WelcomeTomorrow.shared.refresh() }
    }
}

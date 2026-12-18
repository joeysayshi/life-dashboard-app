import SwiftUI

// MARK: - "Tomorrow" on the Today screen in the evening

/// A small "Tomorrow" line on the Today screen, just under the "Due today" panel (daily feature, 30 Nov,
/// the main-window twin of the welcome screen's Tomorrow line): from 6 pm (or the hour you pick) it shows
/// tomorrow's first calendar event and how many tasks and reminders are due tomorrow, with the first names:
/// "Tomorrow  ·  Dentist at 9:00 am, then 2 more  ·  3 due: Call the dentist, Buy milk and 1 more".
/// Click the event to open the Calendar screen, the rest to open Tasks (or Reminders); hover for the
/// whole list; right-click to hide it. Shows nothing before the hour, or when tomorrow has nothing on it.
/// It shows even when nothing is due today (so the Due today panel itself is hidden).
///
/// It only reads, with the same helpers as the welcome screen's line (WelcomeTomorrow.tomorrowEvents,
/// WelcomeTomorrow.eventWords, MenuBarTomorrow.items): tasks from AppStore.shared, reminders from
/// RemindersStore and events from CalendarService, and reminders and events only when Life Dashboard
/// already has access (this line never asks). Nothing is changed, stored or sent anywhere.
/// Switches in Settings, General, "Due today", under the Due today panel's: UserDefaults today.tomorrow
/// (on), today.tomorrow.from (hour, 18), today.tomorrow.calendar (on), today.tomorrow.reminders (on) and
/// today.tomorrow.tasks (on).
@MainActor
final class TodayTomorrow: ObservableObject {
    static let shared = TodayTomorrow()

    nonisolated static let key = "today.tomorrow"
    nonisolated static let hourKey = "today.tomorrow.from"
    nonisolated static let calendarKey = "today.tomorrow.calendar"
    nonisolated static let remindersKey = "today.tomorrow.reminders"
    nonisolated static let tasksKey = "today.tomorrow.tasks"

    /// How many names the line shows before "and 2 more"; the Today columns are narrower than the welcome.
    static let shownNames = 2

    private static var defaults: UserDefaults { .standard }
    static var isOn: Bool { defaults.object(forKey: key) as? Bool ?? true }
    static var fromHour: Int { defaults.object(forKey: hourKey) as? Int ?? 18 }
    static var withCalendar: Bool { defaults.object(forKey: calendarKey) as? Bool ?? true }
    static var withReminders: Bool { defaults.object(forKey: remindersKey) as? Bool ?? true }
    static var withTasks: Bool { defaults.object(forKey: tasksKey) as? Bool ?? true }

    /// Tomorrow's events (all-day ones included), read when Today opens and once a minute after.
    @Published private(set) var events: [AgendaEvent] = []
    /// Whether it's past the chosen hour, checked once a minute so the line turns up at 6 pm by itself.
    @Published private(set) var evening = false
    /// Bumped after Reminders loads or a switch changes, so the line reads the list again.
    @Published private(set) var version = 0

    private var timer: Timer?

    private init() {}

    /// Called when the Today screen opens, every 5 minutes while it's open, and on coming back to the app.
    func refresh() {
        check()
        loadReminders()
        version += 1
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in TodayTomorrow.shared.check() }
        }
    }

    /// Reads the hour and tomorrow's events again.
    private func check() {
        let now = Date()
        let isEvening = Day.calendar.component(.hour, from: now) >= TodayTomorrow.fromHour
        if evening != isEvening { evening = isEvening }
        let fresh = (TodayTomorrow.isOn && isEvening && TodayTomorrow.withCalendar)
            ? WelcomeTomorrow.tomorrowEvents(now: now) : []
        if fresh != events { events = fresh }
    }

    /// Asks Reminders for its latest when the Due today panel isn't already doing it.
    private func loadReminders() {
        guard TodayTomorrow.isOn, TodayTomorrow.withReminders, evening else { return }
        let store = RemindersStore.shared
        // Only when Reminders access is already allowed; this line never asks for it.
        guard store.access == .granted else { return }
        let dueLoads = (TodayTomorrow.defaults.object(forKey: TodayDue.key) as? Bool ?? true)
            && (TodayTomorrow.defaults.object(forKey: TodayDue.remindersKey) as? Bool ?? true)
        guard !dueLoads else { return }
        Task { @MainActor in
            await store.load()
            self.version += 1
        }
    }

    /// Open tasks and reminders due tomorrow, following the switches (same order as the menu bar's line).
    func items() -> [MenuBarTomorrow.Item] {
        let reminders = RemindersStore.shared
        return MenuBarTomorrow.items(tasks: AppStore.shared.data.tasks,
                                     reminders: reminders.access == .granted ? reminders.pending : [],
                                     withTasks: TodayTomorrow.withTasks,
                                     withReminders: TodayTomorrow.withReminders)
    }
}

// MARK: - The line

/// The line under "Due today" on the Today screen. Shows nothing until the evening, or when tomorrow is clear
/// and the "+" for planning tomorrow is switched off.
struct TodayTomorrowRow: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var model = TodayTomorrow.shared
    @ObservedObject private var reminders = RemindersStore.shared
    @AppStorage(TodayTomorrow.key) private var isOn = true
    @State private var hovering = false
    // Planning tomorrow from here: the "+" and its box (Views/Today/TodayTomorrowPlan.swift).
    @AppStorage(TodayTomorrowPlan.addKey) private var canAdd = true
    @State private var isAdding = false
    @State private var pulse = false

    var body: some View {
        let _ = (store.data.tasks.count, reminders.pending.count, model.version)
        let list = model.items()
        let eventText = WelcomeTomorrow.eventWords(model.events)
        // With the "+" on, the line shows in the evening even when tomorrow is clear, so there's somewhere to plan from.
        if isOn && model.evening && (eventText != nil || !list.isEmpty || canAdd || isAdding) {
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
                        .layoutPriority(1)
                        .contentShape(Rectangle())
                        .onTapGesture { Router.shared.pane = .calendar }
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
                            Text(WelcomeCaptureTomorrow.names(list.map(\.title), shown: TodayTomorrow.shownNames))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { Router.shared.pane = target(list) }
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
                .contextMenu {
                    if canAdd {
                        Button("Add something for tomorrow") {
                            withAnimation(.easeOut(duration: 0.2)) { isAdding = true }
                        }
                        Divider()
                    }
                    Button("Open Calendar") { Router.shared.pane = .calendar }
                    Button("Open Tasks") { Router.shared.pane = .tasks }
                    Button("Open Reminders") { Router.shared.pane = .reminders }
                    Divider()
                    Button("Hide Tomorrow on Today") { isOn = false }
                }
                if isAdding && canAdd {
                    TodayTomorrowAddBox(isAdding: $isAdding)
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
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground()
            .overlay(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.04 : 0))
                    .allowsHitTesting(false)
            )
            .onHover { inside in
                withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
            }
            .transition(.opacity)
        }
    }

    private var dot: some View {
        Text("·")
            .font(.callout)
            .foregroundStyle(.tertiary)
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

/// The "Tomorrow" switches in Settings, General, "Due today", under the Due today panel's.
struct TodayTomorrowSettings: View {
    @AppStorage(TodayTomorrow.key) private var isOn = true
    @AppStorage(TodayTomorrow.hourKey) private var fromHour = 18
    @AppStorage(TodayTomorrow.calendarKey) private var calendar = true
    @AppStorage(TodayTomorrow.remindersKey) private var reminders = true
    @AppStorage(TodayTomorrow.tasksKey) private var tasks = true

    var body: some View {
        Group {
            Toggle("Tomorrow on Today: in the evening, tomorrow's first event and what's due, under Due today", isOn: $isOn)
                .help("A small \u{201C}Tomorrow · Dentist at 9:00 am · 3 due: Call the dentist, Buy milk and 1 more\u{201D} line. Click it to open Calendar or Tasks; hover for the whole list.")
            if isOn {
                Picker("Show it from", selection: $fromHour) {
                    ForEach(12...23, id: \.self) { hour in
                        Text(MenuBarTomorrow.hourLabel(hour)).tag(hour)
                    }
                }
                Toggle("Tomorrow's first calendar event", isOn: $calendar)
                    .help("Needs Calendar allowed for Life Dashboard; this line never asks for it.")
                Toggle("Include Apple Reminders", isOn: $reminders)
                    .help("Needs Reminders allowed for Life Dashboard (on the Reminders screen); this line never asks for it.")
                Toggle("Include tasks from the Tasks screen", isOn: $tasks)
                // The "+" box for planning tomorrow from here (Views/Today/TodayTomorrowPlan.swift).
                TodayTomorrowPlanSettings()
            }
        }
        .onChange(of: isOn) { _, _ in TodayTomorrow.shared.refresh() }
        .onChange(of: fromHour) { _, _ in TodayTomorrow.shared.refresh() }
        .onChange(of: calendar) { _, _ in TodayTomorrow.shared.refresh() }
        .onChange(of: reminders) { _, _ in TodayTomorrow.shared.refresh() }
        .onChange(of: tasks) { _, _ in TodayTomorrow.shared.refresh() }
    }
}

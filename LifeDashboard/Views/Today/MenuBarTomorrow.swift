import SwiftUI
import AppKit

// MARK: - "Tomorrow: 3" in the menu bar panel in the evening

/// A small "Tomorrow" line in the menu bar panel, just under "Due today" (daily feature, 29 Nov,
/// the next step on from "For tomorrow" under the welcome screen's capture box): from 6 pm it says
/// how many tasks and reminders are due tomorrow and the first names
/// ("Tomorrow: 3 · Call the dentist, Buy milk and 1 more"), so tomorrow's list can be glanced at
/// in the evening without opening anything. Hover for the whole list; click it to open the Tasks
/// (or Reminders) screen; right-click to hide it. A "+" at the end adds something for tomorrow, and
/// things moved here from Due today show joining the count (Views/Today/MenuBarTomorrowPlan.swift).
///
/// It only reads: tasks from AppStore.shared and reminders from RemindersStore, and reminders only
/// when Life Dashboard already has Reminders access (the panel never asks). Nothing is changed,
/// stored or sent anywhere. It shows nothing before the chosen hour or when nothing is due tomorrow.
/// Switches in Settings, General, "Menu bar panel", under Due today: UserDefaults menuBar.tomorrow (on),
/// menuBar.tomorrow.from (hour, 18), menuBar.tomorrow.reminders (on) and menuBar.tomorrow.tasks (on).
enum MenuBarTomorrow {
    static let key = "menuBar.tomorrow"
    static let hourKey = "menuBar.tomorrow.from"
    static let remindersKey = "menuBar.tomorrow.reminders"
    static let tasksKey = "menuBar.tomorrow.tasks"

    /// How many names the line shows before "and 2 more", so it stays on one line.
    static let shownNames = 2

    /// One thing due tomorrow.
    struct Item: Equatable {
        var title: String
        var isReminder: Bool
        /// A reminder's time, when it has one.
        var time: Date?
    }

    /// Whether the line shows yet: from the chosen hour until midnight.
    static func isShowing(now: Date, fromHour: Int) -> Bool {
        Day.calendar.component(.hour, from: now) >= fromHour
    }

    /// Open tasks and reminders due tomorrow: timed reminders first by time, then the rest by name.
    static func items(tasks: [TaskItem], reminders: [ReminderItem], withTasks: Bool, withReminders: Bool,
                      now: Date = Date()) -> [Item] {
        let tomorrow = Day.adding(1, to: Day.start(now))
        var found: [Item] = []
        if withTasks {
            for task in tasks where !task.isDone {
                guard let due = task.due, Day.isSameDay(due, tomorrow) else { continue }
                found.append(Item(title: task.title, isReminder: false, time: nil))
            }
        }
        if withReminders {
            for reminder in reminders where !reminder.isCompleted {
                guard let due = reminder.due, Day.isSameDay(due, tomorrow) else { continue }
                found.append(Item(title: reminder.title, isReminder: true, time: reminder.hasTime ? due : nil))
            }
        }
        return found.sorted { a, b in
            switch (a.time, b.time) {
            case let (x?, y?) where x != y: return x < y
            case (.some, .none): return true
            case (.none, .some): return false
            default: return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
        }
    }

    /// "6:00 pm" for the hour picker.
    static func hourLabel(_ hour: Int) -> String {
        let date = Day.calendar.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// The line itself. Checks the time once a minute while the panel is open.
@MainActor
struct MenuBarTomorrowRow: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var reminders = RemindersStore.shared
    @AppStorage(MenuBarTomorrow.key) private var isOn = true
    @AppStorage(MenuBarTomorrow.hourKey) private var fromHour = 18
    @AppStorage(MenuBarTomorrow.remindersKey) private var withReminders = true
    @AppStorage(MenuBarTomorrow.tasksKey) private var withTasks = true
    // Planning tomorrow from here: the "+" box and things moved from Due today joining the count
    // (Views/Today/MenuBarTomorrowPlan.swift).
    @ObservedObject private var due = WelcomeDue.onMenuBar
    @AppStorage(MenuBarTomorrowPlan.addKey) private var canAdd = true
    @AppStorage(MenuBarTomorrowPlan.joiningKey) private var joining = true
    @State private var isAdding = false
    @State private var pulse = false
    /// Opens a screen in the main window.
    let open: (Pane) -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            line(now: context.date)
        }
        .onAppear(perform: loadReminders)
        // The count gives a small pulse when something joins it from here (added or moved).
        .onChange(of: currentList(now: Date()).count) { old, new in
            guard new > old, isAdding || (joining && MenuBarTomorrowPlan.movedToTomorrow() > 0) else { return }
            withAnimation(.spring(duration: 0.3)) { pulse = true }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                withAnimation(.easeOut(duration: 0.3)) { pulse = false }
            }
        }
    }

    /// Open tasks and reminders due tomorrow, following the switches.
    private func currentList(now: Date) -> [MenuBarTomorrow.Item] {
        MenuBarTomorrow.items(tasks: store.data.tasks,
                              reminders: reminders.access == .granted ? reminders.pending : [],
                              withTasks: withTasks, withReminders: withReminders, now: now)
    }

    @ViewBuilder
    private func line(now: Date) -> some View {
        let evening = MenuBarTomorrow.isShowing(now: now, fromHour: fromHour)
        // Lines moved here from Due today show the line even before the evening hour.
        let moved = joining ? MenuBarTomorrowPlan.movedToTomorrow(now: now) : 0
        if isOn && (evening || moved > 0 || isAdding) {
            let list = currentList(now: now)
            if !list.isEmpty || (canAdd && evening) || isAdding {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "sunrise")
                                .font(.caption)
                                .foregroundStyle(Theme.accent)
                            Text(list.isEmpty ? "Tomorrow: nothing yet" : "Tomorrow: \(list.count)")
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(pulse ? Theme.accent : Color.primary)
                                .scaleEffect(pulse ? 1.12 : 1, anchor: .leading)
                            if !list.isEmpty {
                                Text("·")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                Text(WelcomeCaptureTomorrow.names(list.map(\.title), shown: MenuBarTomorrow.shownNames))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            if moved > 0 {
                                Text("· \(moved) just moved")
                                    .font(.caption)
                                    .foregroundStyle(Theme.accent)
                                    .lineLimit(1)
                                    .fixedSize()
                                    .transition(.opacity)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { open(target(list)) }
                        .help(list.isEmpty ? "Nothing due tomorrow yet." + (canAdd ? " Click + to add something." : "") : fullList(list))
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel(list.isEmpty ? "Tomorrow, nothing yet"
                                            : "Tomorrow, \(list.count): " + list.map(\.title).joined(separator: ", "))
                        if canAdd {
                            MenuBarTomorrowPlusButton(isAdding: $isAdding)
                        }
                    }
                    .contextMenu {
                        if canAdd {
                            Button("Add something for tomorrow") {
                                withAnimation(.easeOut(duration: 0.2)) { isAdding = true }
                            }
                            Divider()
                        }
                        Button("Open Tasks") { open(.tasks) }
                        Button("Open Reminders") { open(.reminders) }
                        Divider()
                        Button("Hide Tomorrow here") { isOn = false }
                    }
                    if isAdding && canAdd {
                        MenuBarTomorrowAddBox(isAdding: $isAdding)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: moved)
                .transition(.opacity)
            }
        }
    }

    /// Tasks when anything on the list is a task, otherwise Reminders.
    private func target(_ list: [MenuBarTomorrow.Item]) -> Pane {
        list.contains(where: { !$0.isReminder }) ? .tasks : .reminders
    }

    /// The tooltip: every name, with a reminder's time.
    private func fullList(_ list: [MenuBarTomorrow.Item]) -> String {
        let lines = list.map { item -> String in
            if let time = item.time { return "\(item.title), \(time.formatted(date: .omitted, time: .shortened))" }
            return item.title
        }
        return "Due tomorrow:\n" + lines.joined(separator: "\n") + "\n\nClick to open " + (target(list) == .tasks ? "Tasks." : "Reminders.")
    }

    /// Asks Reminders for its latest when "Due today" isn't already doing it as the panel opens.
    private func loadReminders() {
        guard isOn, withReminders, reminders.access == .granted else { return }
        let dueLoads = WelcomeDue.onMenuBar.enabled && WelcomeDue.onMenuBar.withReminders
        guard !dueLoads, MenuBarTomorrow.isShowing(now: Date(), fromHour: fromHour) else { return }
        Task { @MainActor in await RemindersStore.shared.load() }
    }
}

// MARK: - Switches

/// The "Tomorrow" switches in Settings, General, "Menu bar panel", under Due today's.
struct MenuBarTomorrowSettings: View {
    @AppStorage(MenuBarTomorrow.key) private var isOn = true
    @AppStorage(MenuBarTomorrow.hourKey) private var fromHour = 18
    @AppStorage(MenuBarTomorrow.remindersKey) private var reminders = true
    @AppStorage(MenuBarTomorrow.tasksKey) private var tasks = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Tomorrow in the menu bar panel in the evening: how many are due and the first names", isOn: $isOn)
                .help("A small \u{201C}Tomorrow: 3 · Call the dentist, Buy milk and 1 more\u{201D} line under Due today. Hover for the whole list, click to open Tasks, right-click to hide it.")
            Group {
                Picker("Show it from", selection: $fromHour) {
                    ForEach(12...23, id: \.self) { hour in
                        Text(MenuBarTomorrow.hourLabel(hour)).tag(hour)
                    }
                }
                .pickerStyle(.menu)
                .fixedSize()
                Toggle("Include Apple Reminders", isOn: $reminders)
                    .help("Needs Reminders allowed for Life Dashboard (on the Reminders screen); the menu bar panel never asks for it.")
                Toggle("Include tasks from the Tasks screen", isOn: $tasks)
                // The "+" box and things moved from Due today joining the count (MenuBarTomorrowPlan.swift).
                MenuBarTomorrowPlanSettings()
            }
            .padding(.leading, 20)
            .disabled(!isOn)
        }
    }
}

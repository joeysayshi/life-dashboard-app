import SwiftUI

// MARK: - What's due today on the Today screen

/// "Due today" on the Today screen (daily feature, 29 Nov, the same list as the welcome screen's):
/// a small numbered panel with everything due today and anything overdue, from the Tasks screen and
/// Apple Reminders together, overdue first, then by time. Each line has a tick (click again to take it
/// back) and a "Tomorrow" button that moves its due date to tomorrow, keeping a reminder's time, with
/// Undo on the line straight after.
///
/// It uses its own copy of the welcome screen's list (WelcomeDue.onToday in TapIn/WelcomeDue.swift), so
/// ticks and moves here stay on screen with Undo while the Today screen is open, and it follows its
/// own switches. Reminders are only read when Life Dashboard already has Reminders access; this panel
/// never asks. Tasks sync as usual, Reminders change through EventKit; nothing new is sent anywhere.
/// Switches in Settings, General, "Due today": UserDefaults today.due (on), today.due.reminders (on)
/// and today.due.tasks (on).
enum TodayDue {
    static let key = "today.due"
    static let remindersKey = "today.due.reminders"
    static let tasksKey = "today.due.tasks"
}

/// The panel. Shows nothing when it's switched off or nothing is due or overdue.
struct TodayDuePanel: View {
    @ObservedObject private var due = WelcomeDue.onToday
    @AppStorage(TodayDue.key) private var isOn = true

    var body: some View {
        if isOn && !due.items.isEmpty {
            Panel("Due today") {
                HStack(spacing: 10) {
                    let overdue = due.items.filter { $0.overdue && due.changes[$0.id] == nil }.count
                    Text(due.leftCount == 0 ? "All done" : "\(due.leftCount) to do" + (overdue > 0 ? ", \(overdue) overdue" : ""))
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(due.leftCount == 0 ? Theme.good : (overdue > 0 ? Theme.warn : Color.secondary))
                        .contentTransition(.numericText())
                    Menu {
                        Button("Open Tasks") { Router.shared.pane = .tasks }
                        Button("Open Reminders") { Router.shared.pane = .reminders }
                        Divider()
                        Button("Not now") { isOn = false }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .foregroundStyle(.secondary)
                    .help("Open Tasks or Reminders, or hide this panel (Settings, General, Due today brings it back)")
                }
            } content: {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(due.items.enumerated()), id: \.element.id) { index, item in
                        WelcomeDueLine(number: index + 1, item: item, change: due.changes[item.id],
                                       model: due, compact: true)
                    }
                    if due.total > due.items.count {
                        Button("And \(due.total - due.items.count) more on the Tasks screen") {
                            Router.shared.pane = .tasks
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: due.changes)
            }
        }
    }
}

// MARK: - Switches

/// The "Due today" switches in Settings, General.
struct TodayDueSettings: View {
    @AppStorage(TodayDue.key) private var isOn = true
    @AppStorage(TodayDue.remindersKey) private var reminders = true
    @AppStorage(TodayDue.tasksKey) private var tasks = true

    var body: some View {
        Group {
            Toggle("Due today: a numbered list with a tick and Tomorrow on each, on Today", isOn: $isOn)
                .help("Tasks and reminders due today and anything overdue. Tick one off, or move it to tomorrow (Undo puts it back).")
            if isOn {
                Toggle("Include Apple Reminders", isOn: $reminders)
                    .help("Needs Reminders allowed for Life Dashboard (on the Reminders screen); this panel never asks for it.")
                Toggle("Include tasks from the Tasks screen", isOn: $tasks)
                    .help("Turn off to see only reminders here, since today's tasks are also in Today's list.")
            }
            Text("Up to \(WelcomeDue.limit) lines, overdue first. Reads Tasks and Reminders on this Mac; nothing goes online.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onChange(of: isOn) { _, _ in WelcomeDue.onToday.refresh() }
        .onChange(of: reminders) { _, _ in WelcomeDue.onToday.refresh() }
        .onChange(of: tasks) { _, _ in WelcomeDue.onToday.refresh() }
    }
}

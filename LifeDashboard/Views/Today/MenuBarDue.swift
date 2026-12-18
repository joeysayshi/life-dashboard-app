import SwiftUI
import AppKit

// MARK: - "Due today" in the menu bar panel

/// "Due today" in the menu bar panel (daily feature, 29 Nov, the same list as the welcome screen's and
/// the Today panel's): a short block above "Today's list" saying how many are left ("3 left, 1 overdue")
/// and the top three lines, overdue first, then by time, each with a tick (click again to take it back)
/// and a small "Tomorrow" arrow that moves its due date to tomorrow, keeping a reminder's time, with
/// Undo on the line straight after. "And 2 more" opens the Reminders (or Tasks) screen.
///
/// It uses its own copy of the welcome screen's list (WelcomeDue.onMenuBar in TapIn/WelcomeDue.swift),
/// so ticks and moves stay on the line with Undo each time the panel opens, until the next day.
/// By default it only shows Apple Reminders, because today's tasks are already in the panel's
/// "Today's list" just below; "Include tasks from the Tasks screen" adds them.
/// Reminders are only read when Life Dashboard already has Reminders access; the panel never asks.
/// Tasks sync as usual, Reminders change through EventKit; nothing new is sent anywhere.
/// Switches in Settings, General, "Menu bar panel": UserDefaults menuBar.due (on),
/// menuBar.due.reminders (on) and menuBar.due.tasks (off).
enum MenuBarDue {
    static let key = "menuBar.due"
    static let remindersKey = "menuBar.due.reminders"
    static let tasksKey = "menuBar.due.tasks"

    /// How many lines the panel shows, so it stays short.
    static let shown = 3
}

/// The block itself. Shows nothing when it's switched off or nothing is due or overdue.
@MainActor
struct MenuBarDueRow: View {
    @ObservedObject private var due = WelcomeDue.onMenuBar
    @AppStorage(MenuBarDue.key) private var isOn = true
    @AppStorage(MenuBarDue.tasksKey) private var withTasks = false
    /// Opens a screen in the main window.
    let open: (Pane) -> Void

    var body: some View {
        if isOn && !due.items.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("Due today")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    let overdue = due.items.filter { $0.overdue && due.changes[$0.id] == nil }.count
                    Text(due.leftCount == 0 ? "All done" : "\(due.leftCount) left" + (overdue > 0 ? ", \(overdue) overdue" : ""))
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(due.leftCount == 0 ? Theme.good : (overdue > 0 ? Theme.warn : Color.secondary))
                        .contentTransition(.numericText())
                    Spacer(minLength: 0)
                }
                ForEach(Array(due.items.prefix(MenuBarDue.shown))) { item in
                    MenuBarDueLine(item: item, change: due.changes[item.id], model: due)
                }
                if due.total > MenuBarDue.shown {
                    Button("and \(due.total - MenuBarDue.shown) more") {
                        open(withTasks ? .tasks : .reminders)
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(withTasks ? "See everything on the Tasks screen" : "See everything on the Reminders screen")
                }
            }
            .animation(.easeOut(duration: 0.2), value: due.changes)
            .contextMenu {
                Button("Open Reminders") { open(.reminders) }
                Button("Open Tasks") { open(.tasks) }
                Divider()
                // The count beside the menu bar icon (Views/Today/MenuBarDueCount.swift).
                Button(MenuBarDueCount.shared.isOn ? "Hide the count beside the menu bar icon" : "Show the count beside the menu bar icon") {
                    MenuBarDueCount.shared.isOn.toggle()
                }
                Button("Hide Due today here") { isOn = false }
            }
        }
    }
}

/// One line: tick, title, where it lives or its time, and a small "Tomorrow" arrow (Undo once moved).
@MainActor
struct MenuBarDueLine: View {
    let item: WelcomeDue.Item
    let change: WelcomeDue.Change?
    let model: WelcomeDue
    @State private var hovering = false

    var body: some View {
        let ticked = change == .ticked
        let moved: Date? = {
            if case .moved(_, _, let to) = change { return to }
            return nil
        }()
        HStack(spacing: 8) {
            CheckCircle(isOn: ticked, color: item.color, size: 18) {
                withAnimation(.spring(duration: 0.3)) { model.toggle(item) }
            }
            .disabled(moved != nil)
            .opacity(moved != nil ? 0.35 : 1)
            .help(ticked ? "Done. Click to undo." : "Tick off")
            Text(item.title)
                .lineLimit(1)
                .truncationMode(.tail)
                .strikethrough(ticked || moved != nil, color: .secondary)
                .foregroundStyle(ticked || moved != nil ? Color.secondary : Color.primary)
            Spacer(minLength: 4)
            Text(detail(moved: moved))
                .font(.caption)
                .lineLimit(1)
                .foregroundStyle(item.overdue && change == nil ? Theme.warn : Color.secondary)
            if moved != nil {
                Button("Undo") {
                    withAnimation(.easeOut(duration: 0.2)) { model.undoMove(item) }
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .help("Put it back on its old date")
            } else if !ticked {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { model.moveToTomorrow(item) }
                } label: {
                    Image(systemName: "arrow.turn.up.right")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .opacity(hovering ? 1 : 0.5)
                .help(item.isReminder && item.hasTime
                      ? "Move it to tomorrow at \(item.due.formatted(date: .omitted, time: .shortened))"
                      : "Move it to tomorrow")
            }
        }
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .help("\(item.place)" + (item.overdue ? ", overdue" : ""))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.title), \(item.place), \(detail(moved: moved))")
    }

    /// Short, so the title gets the room: "5:00 pm", "overdue", "since Tue", "tomorrow".
    private func detail(moved: Date?) -> String {
        if let moved { return Day.relativePhrase(moved) }
        if item.overdue {
            return Day.isSameDay(item.due, Date()) ? "overdue" : "since \(Day.relativePhrase(item.due))"
        }
        return item.hasTime ? item.due.formatted(date: .omitted, time: .shortened) : item.place
    }
}

// MARK: - Switches

/// The "Due today" switches in Settings, General, "Menu bar panel".
struct MenuBarDueSettings: View {
    @AppStorage(MenuBarDue.key) private var isOn = true
    @AppStorage(MenuBarDue.remindersKey) private var reminders = true
    @AppStorage(MenuBarDue.tasksKey) private var tasks = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Due today in the menu bar panel: how many are left and the top three, with a tick", isOn: $isOn)
                .help("Reminders due today and anything overdue, above Today's list. Tick one off, or the arrow moves it to tomorrow (Undo puts it back). Right-click it to hide it.")
            Group {
                Toggle("Include Apple Reminders", isOn: $reminders)
                    .help("Needs Reminders allowed for Life Dashboard (on the Reminders screen); the menu bar panel never asks for it.")
                Toggle("Include tasks from the Tasks screen", isOn: $tasks)
                    .help("Off at first, since today's tasks are already in the panel's Today's list just below.")
            }
            .padding(.leading, 20)
            .disabled(!isOn)
        }
        .onChange(of: isOn) { _, _ in WelcomeDue.onMenuBar.refresh() }
        .onChange(of: reminders) { _, _ in WelcomeDue.onMenuBar.refresh() }
        .onChange(of: tasks) { _, _ in WelcomeDue.onMenuBar.refresh() }
    }
}

import SwiftUI
import AppKit

// MARK: - Plan tomorrow from the menu bar panel

/// Planning tomorrow from the menu bar panel's "Tomorrow" line (daily feature, 29 Nov, Joey's request
/// at the top of the ideas list; the next step on from "Tomorrow: 3" in Views/Today/MenuBarTomorrow.swift).
///
/// - A small "+" at the end of the Tomorrow line opens an "Add something for tomorrow" box under it.
///   Return adds it due tomorrow (a task on the Tasks screen, or a reminder with no time in your default
///   Reminders list, whichever you pick), the box stays open for the next one, and a small
///   "Added “Buy milk” for tomorrow · Undo" note shows for a few seconds. Escape closes the box.
///   In the evening the line now shows even when nothing is due tomorrow yet ("Tomorrow: nothing yet"),
///   so there's always somewhere to plan from.
/// - When the arrow on a "Due today" line moves something to tomorrow, the Tomorrow line shows it
///   joining: the count ticks up with a small pulse and "1 just moved" sits beside it. That works
///   before the evening hour too, so the move is never silent.
///
/// Undo takes an added task off again, or ticks an added reminder off (nothing in Reminders is deleted).
/// Reminders are only added when Life Dashboard already has Reminders access; otherwise it adds to
/// Tasks and says so. Tasks sync as usual, Reminders change through EventKit; nothing new is sent anywhere.
/// Switches in Settings, General, "Menu bar panel", under the Tomorrow ones: UserDefaults
/// menuBar.tomorrow.add (on), menuBar.tomorrow.addTo ("tasks" or "reminders", tasks) and
/// menuBar.tomorrow.joining (on).
enum MenuBarTomorrowPlan {
    static let addKey = "menuBar.tomorrow.add"
    static let addToKey = "menuBar.tomorrow.addTo"
    static let joiningKey = "menuBar.tomorrow.joining"

    /// What was just added, so Undo can take it back.
    enum Added: Equatable {
        case task(UUID)
        case reminder(title: String)
    }

    /// Start of tomorrow.
    static func tomorrow(now: Date = Date()) -> Date {
        Day.adding(1, to: Day.start(now))
    }

    /// How many "Due today" lines in the menu bar panel were moved to tomorrow (and not put back).
    @MainActor
    static func movedToTomorrow(now: Date = Date()) -> Int {
        let target = tomorrow(now: now)
        return WelcomeDue.onMenuBar.changes.values.filter { change in
            if case .moved(_, _, let to) = change { return Day.isSameDay(to, target) }
            return false
        }.count
    }

    /// Adds something due tomorrow. Returns what was added and a short note, or nil and why not.
    @MainActor
    static func add(_ raw: String) -> (added: Added?, note: String) {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return (nil, "") }
        let day = tomorrow()
        let wantsReminders = UserDefaults.standard.string(forKey: addToKey) == "reminders"
        let reminders = RemindersStore.shared
        if wantsReminders && reminders.access == .granted {
            if reminders.add(title: title, listID: nil, due: day, hasTime: false) {
                return (.reminder(title: title), "Added \u{201C}\(title)\u{201D} to Reminders for tomorrow")
            }
            return (nil, "Couldn't add that to Reminders")
        }
        guard let task = AppStore.shared.addTask(title, due: day) else { return (nil, "Couldn't add that") }
        let note = wantsReminders
            ? "Added \u{201C}\(title)\u{201D} to Tasks for tomorrow (Reminders isn't allowed yet)"
            : "Added \u{201C}\(title)\u{201D} for tomorrow"
        return (.task(task.id), note)
    }

    /// Takes back something just added: a task comes off the list again, a reminder is ticked off.
    @MainActor
    static func undo(_ added: Added) {
        switch added {
        case .task(let id):
            AppStore.shared.deleteTask(id)
        case .reminder(let title):
            let store = RemindersStore.shared
            let day = tomorrow()
            if let reminder = store.pending.first(where: { reminder in
                reminder.title == title && (reminder.due.map { Day.isSameDay($0, day) } ?? false)
            }) {
                store.setDone(reminder, true)
            }
        }
    }
}

/// The "+" button at the end of the Tomorrow line.
struct MenuBarTomorrowPlusButton: View {
    @Binding var isAdding: Bool
    @State private var hovering = false

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { isAdding.toggle() }
        } label: {
            Image(systemName: isAdding ? "minus.circle" : "plus.circle")
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(isAdding ? Theme.accent : Color.secondary)
        .opacity(hovering || isAdding ? 1 : 0.6)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .help(isAdding ? "Close the box" : "Add something for tomorrow")
        .accessibilityLabel(isAdding ? "Close the add box" : "Add something for tomorrow")
    }
}

/// The box under the Tomorrow line: type, Return, and it's on tomorrow's list.
@MainActor
struct MenuBarTomorrowAddBox: View {
    @Binding var isAdding: Bool
    @AppStorage(MenuBarTomorrowPlan.addToKey) private var addTo = "tasks"
    @State private var draft = ""
    @State private var note = ""
    @State private var lastAdded: MenuBarTomorrowPlan.Added?
    @State private var noteTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(addTo == "reminders" ? "Add a reminder for tomorrow" : "Add something for tomorrow", text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(add)
                .onExitCommand {
                    withAnimation(.easeOut(duration: 0.2)) { isAdding = false }
                }
            if !note.isEmpty {
                HStack(spacing: 6) {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if lastAdded != nil {
                        Button("Undo") {
                            if let lastAdded { MenuBarTomorrowPlan.undo(lastAdded) }
                            lastAdded = nil
                            show("Taken back")
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .help("Take it off tomorrow's list again")
                    }
                    Spacer(minLength: 0)
                }
                .transition(.opacity)
            }
        }
        .padding(.leading, 18)
        .onAppear { focused = true }
        .onDisappear { noteTask?.cancel() }
    }

    private func add() {
        let result = MenuBarTomorrowPlan.add(draft)
        guard !result.note.isEmpty else { return }
        if result.added != nil { draft = "" }
        lastAdded = result.added
        show(result.note)
        focused = true
    }

    /// Shows a short note for a few seconds.
    private func show(_ text: String) {
        noteTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { note = text }
        noteTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                note = ""
                lastAdded = nil
            }
        }
    }
}

// MARK: - Switches

/// The planning switches, shown under the Tomorrow ones in Settings, General, "Menu bar panel".
struct MenuBarTomorrowPlanSettings: View {
    @AppStorage(MenuBarTomorrowPlan.addKey) private var canAdd = true
    @AppStorage(MenuBarTomorrowPlan.addToKey) private var addTo = "tasks"
    @AppStorage(MenuBarTomorrowPlan.joiningKey) private var joining = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("A \u{201C}+\u{201D} on the Tomorrow line to add something for tomorrow", isOn: $canAdd)
                .help("Opens a small box under the line; Return adds it due tomorrow, Escape closes it. In the evening the line shows even when nothing is due tomorrow yet.")
            if canAdd {
                Picker("Add them to", selection: $addTo) {
                    Text("Tasks").tag("tasks")
                    Text("Apple Reminders").tag("reminders")
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .padding(.leading, 20)
                .help("Reminders go into your default list, due tomorrow with no time. Needs Reminders allowed for Life Dashboard; otherwise they go to Tasks.")
            }
            Toggle("Show things moved from Due today joining the Tomorrow count", isOn: $joining)
                .help("When the arrow on a Due today line moves it to tomorrow, the Tomorrow line shows (even before the evening), the count pulses and says \u{201C}1 just moved\u{201D}.")
        }
    }
}

import SwiftUI

// MARK: - Plan tomorrow from the Today screen

/// Planning tomorrow from the Today screen's "Tomorrow" line (daily feature, 30 Nov, the top idea in the
/// ideas list; the main-window twin of the menu bar panel's "+" in Views/Today/MenuBarTomorrowPlan.swift).
///
/// - A small "+" at the right of the Tomorrow line opens an "Add something for tomorrow" box inside the card.
///   Return adds it due tomorrow (a task on the Tasks screen, or a reminder with no time in your default
///   Reminders list, whichever you pick), the box stays open for the next one, and a small
///   "Added “Buy milk” for tomorrow · Undo" note shows for a few seconds. Escape closes the box.
/// - In the evening the line now shows even when nothing is on tomorrow yet ("Tomorrow · nothing yet"),
///   so there's always somewhere to plan from. The count gives a small pulse as things join it.
///
/// Undo takes an added task off again, or ticks an added reminder off (nothing in Reminders is deleted),
/// with the same helper as the menu bar's box (MenuBarTomorrowPlan.undo). Reminders are only added when
/// Life Dashboard already has Reminders access; otherwise it adds to Tasks and says so. Tasks sync as usual,
/// Reminders change through EventKit; nothing new is sent anywhere.
/// Switches in Settings, General, "Due today", under the Today screen's Tomorrow ones: UserDefaults
/// today.tomorrow.add (on) and today.tomorrow.addTo ("tasks" or "reminders", tasks). Separate from the
/// menu bar panel's.
enum TodayTomorrowPlan {
    static let addKey = "today.tomorrow.add"
    static let addToKey = "today.tomorrow.addTo"

    /// Adds something due tomorrow. Returns what was added and a short note, or nil and why not.
    @MainActor
    static func add(_ raw: String) -> (added: MenuBarTomorrowPlan.Added?, note: String) {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return (nil, "") }
        let day = MenuBarTomorrowPlan.tomorrow()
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
}

/// The "+" at the right of the Today screen's Tomorrow line.
struct TodayTomorrowPlusButton: View {
    @Binding var isAdding: Bool
    @State private var hovering = false

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { isAdding.toggle() }
        } label: {
            Image(systemName: isAdding ? "minus.circle" : "plus.circle")
                .font(.callout)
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

/// The box inside the Tomorrow card: type, Return, and it's on tomorrow's list.
@MainActor
struct TodayTomorrowAddBox: View {
    @Binding var isAdding: Bool
    @AppStorage(TodayTomorrowPlan.addToKey) private var addTo = "tasks"
    @State private var draft = ""
    @State private var note = ""
    @State private var lastAdded: MenuBarTomorrowPlan.Added?
    @State private var noteTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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
        .padding(.leading, 26)
        .onAppear { focused = true }
        .onDisappear { noteTask?.cancel() }
    }

    private func add() {
        let result = TodayTomorrowPlan.add(draft)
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

/// The planning switches, shown under the Today screen's Tomorrow ones in Settings, General, "Due today".
struct TodayTomorrowPlanSettings: View {
    @AppStorage(TodayTomorrowPlan.addKey) private var canAdd = true
    @AppStorage(TodayTomorrowPlan.addToKey) private var addTo = "tasks"

    var body: some View {
        Toggle("A \u{201C}+\u{201D} on the Tomorrow line to add something for tomorrow", isOn: $canAdd)
            .help("Opens a small box in the card; Return adds it due tomorrow, Escape closes it. In the evening the line shows even when nothing is on tomorrow yet.")
        if canAdd {
            Picker("Add them to", selection: $addTo) {
                Text("Tasks").tag("tasks")
                Text("Apple Reminders").tag("reminders")
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .help("Reminders go into your default list, due tomorrow with no time. Needs Reminders allowed for Life Dashboard; otherwise they go to Tasks.")
        }
    }
}

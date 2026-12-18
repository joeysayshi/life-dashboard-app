import SwiftUI

// MARK: - Plan tomorrow from the welcome screen

/// Planning tomorrow from the welcome screen's evening "Tomorrow" line (daily feature, 30 Nov, the top
/// idea in the ideas list; the welcome screen's twin of the Today screen's "+" in
/// Views/Today/TodayTomorrowPlan.swift and the menu bar panel's in Views/Today/MenuBarTomorrowPlan.swift).
///
/// - A small "+" at the right of the Tomorrow line opens an "Add something for tomorrow" box under it.
///   Return adds it due tomorrow (a task on the Tasks screen, or a reminder with no time in your default
///   Reminders list, whichever you pick), the box stays open for the next one, and a small
///   "Added “Buy milk” for tomorrow · Undo" note shows for a few seconds. Escape leaves the box, and an
///   empty box then closes by itself.
/// - In the evening the line now shows even when nothing is on tomorrow yet ("Tomorrow · nothing yet"),
///   so there's always somewhere to plan from right after tapping in. The count gives a small pulse as
///   things join it.
/// - Typing keeps the welcome screen open (WelcomeWindow.stayOpen), like Quick capture.
///
/// Undo takes an added task off again, or ticks an added reminder off (nothing in Reminders is deleted),
/// with the same helper as the menu bar's box (MenuBarTomorrowPlan.undo). Reminders are only added when
/// Life Dashboard already has Reminders access (the welcome screen never asks); otherwise it adds to Tasks
/// and says so. Tasks sync as usual, Reminders change through EventKit; nothing new is sent anywhere.
/// Switches on the Tap In screen, "Customise the welcome screen", under the welcome's Tomorrow ones:
/// UserDefaults welcome.tomorrow.add (on) and welcome.tomorrow.addTo ("tasks" or "reminders", tasks).
/// Separate from the Today screen's and the menu bar panel's.
enum WelcomeTomorrowPlan {
    static let addKey = "welcome.tomorrow.add"
    static let addToKey = "welcome.tomorrow.addTo"

    static var isOn: Bool { UserDefaults.standard.object(forKey: addKey) as? Bool ?? true }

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

/// The box under the welcome screen's Tomorrow line: type, Return, and it's on tomorrow's list.
@MainActor
struct WelcomeTomorrowAddBox: View {
    @Binding var isAdding: Bool
    @AppStorage(WelcomeTomorrowPlan.addToKey) private var addTo = "tasks"
    @State private var draft = ""
    @State private var note = ""
    @State private var lastAdded: MenuBarTomorrowPlan.Added?
    @State private var noteTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.callout)
                    .foregroundStyle(Theme.accent)
                TextField(addTo == "reminders" ? "Add a reminder for tomorrow" : "Add something for tomorrow",
                          text: $draft)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($focused)
                    .onSubmit(add)
                    .onChange(of: draft) { _, _ in WelcomeWindow.shared.stayOpen() }
                    .accessibilityLabel("Add something for tomorrow")
                if !draft.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("Add", action: add)
                        .buttonStyle(.borderless)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Theme.accent)
                        .help("Or press Return")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(focused ? 0.08 : 0.04))
            )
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
        .onAppear {
            focused = true
            WelcomeWindow.shared.stayOpen()
        }
        // Escape on the welcome screen leaves the box (TapInWindows.swift); an empty box then closes.
        .onChange(of: focused) { _, isFocused in
            guard !isFocused, draft.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            withAnimation(.easeOut(duration: 0.2)) { isAdding = false }
        }
        .onDisappear { noteTask?.cancel() }
    }

    private func add() {
        let result = WelcomeTomorrowPlan.add(draft)
        guard !result.note.isEmpty else { return }
        if result.added != nil { draft = "" }
        lastAdded = result.added
        show(result.note)
        focused = true
        WelcomeWindow.shared.stayOpen()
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

/// The planning switches, shown under the welcome's Tomorrow ones in "Customise the welcome screen".
struct WelcomeTomorrowPlanSettings: View {
    @AppStorage(WelcomeTomorrowPlan.addKey) private var canAdd = true
    @AppStorage(WelcomeTomorrowPlan.addToKey) private var addTo = "tasks"

    var body: some View {
        Toggle(isOn: $canAdd) {
            Label("A \u{201C}+\u{201D} on the Tomorrow line to add something for tomorrow", systemImage: "plus.circle")
        }
        .help("Opens a small box under the line; Return adds it due tomorrow, Escape leaves it. In the evening the line shows even when nothing is on tomorrow yet.")
        if canAdd {
            Picker("Add them to", selection: $addTo) {
                Text("Tasks").tag("tasks")
                Text("Apple Reminders").tag("reminders")
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .padding(.leading, 22)
            .help("Reminders go into your default list, due tomorrow with no time. Needs Reminders allowed for Life Dashboard; otherwise they go to Tasks.")
        }
    }
}

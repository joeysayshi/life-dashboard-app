import SwiftUI
import AppKit

// MARK: - Quick capture on the welcome screen

/// What a quick capture turns into.
enum CaptureKind: String, CaseIterable, Identifiable {
    case task, note

    var id: String { rawValue }

    var title: String { self == .task ? "Task" : "Note" }

    var symbol: String { self == .task ? Pane.tasks.symbol : Pane.journal.symbol }
}

/// One thing saved while the welcome screen is up, kept so it can be undone.
struct CapturedItem: Identifiable {
    let id = UUID()
    let kind: CaptureKind
    let text: String
    /// "Due tomorrow, starred" or "Today's Journal, 9:04 am".
    let detail: String
    /// The task that was added (tasks only).
    let taskID: UUID?
    /// The exact line added to the Journal (notes only).
    let noteLine: String?
    /// The day whose Journal the note went into.
    let day: Date
}

/// Turns what was typed into a task. "!" at the start or end stars it, and "today" or
/// "tomorrow" as the last word sets the due day. Everything else is the title.
enum QuickCaptureParser {
    struct Parsed: Equatable {
        var title: String
        var due: Date?
        var starred: Bool
    }

    static func task(_ raw: String, now: Date = Date()) -> Parsed {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var starred = false
        if text.hasPrefix("!") { starred = true; text.removeFirst() }
        if text.hasSuffix("!") { starred = true; text.removeLast() }
        text = text.trimmingCharacters(in: .whitespaces)
        var due: Date? = nil
        let lower = text.lowercased()
        for (word, days) in [("tomorrow", 1), ("today", 0)] where lower.hasSuffix(" " + word) {
            due = Day.adding(days, to: Day.start(now))
            text = String(text.dropLast(word.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        return Parsed(title: text, due: due, starred: starred)
    }

    /// A short description of what the task will get: "Due tomorrow, starred".
    static func describe(_ parsed: Parsed, now: Date = Date()) -> String {
        var parts: [String] = []
        if let due = parsed.due {
            parts.append(Day.isSameDay(due, now) ? "Due today" : "Due tomorrow")
        }
        if parsed.starred { parts.append(parts.isEmpty ? "Starred" : "starred") }
        return parts.isEmpty ? "No due day" : parts.joined(separator: ", ")
    }
}

extension Notification.Name {
    /// Sent when "/" is pressed on the welcome screen, to put the cursor in the capture box.
    static let welcomeFocusCapture = Notification.Name("welcomeFocusCapture")
}

/// The "Quick capture" block on the welcome screen: type a task or a note and press Return.
/// A task goes straight into Tasks (AppStore.shared, so it syncs like any other); a note is added
/// to the end of today's Journal note with the time. The last few can be undone right there.
/// Typing here never opens an app (the 1 to 8 keys only work outside the box), and it keeps the
/// welcome up while you type. Switched on and off (and moved) on the Tap In screen,
/// "Customise the welcome screen". Which kind was used last is kept in UserDefaults welcome.captureKind.
struct WelcomeCaptureRow: View {
    @EnvironmentObject var store: AppStore
    /// Closes the welcome screen (used by "Open Tasks" / "Open Journal").
    let close: () -> Void

    @AppStorage("welcome.captureKind") private var kindRaw = CaptureKind.task.rawValue
    @State private var text = ""
    @State private var captured: [CapturedItem] = []
    @FocusState private var focused: Bool
    /// "Today" is fixed when the welcome opens, like Today's habits.
    @State private var today = Date()
    /// The Today / Tomorrow button beside the box (TapIn/WelcomeCaptureDay.swift), back to where it
    /// starts each time the welcome opens.
    @State private var day = WelcomeCaptureDay.start
    @AppStorage(WelcomeCaptureDay.key) private var dayButtonOn = true

    private var kind: CaptureKind { CaptureKind(rawValue: kindRaw) ?? .task }

    private var placeholder: String {
        if kind == .task && dayButtonOn && day != .noDay {
            return "Add a task for \(day.title.lowercased())… (! to star)"
        }
        return kind == .task ? "Add a task… (end with today or tomorrow, ! to star)" : "Write a note for today's Journal…"
    }

    /// What was typed as a task, with the day button's day when no day was typed at the end.
    private func parsedTask(_ raw: String) -> QuickCaptureParser.Parsed {
        let parsed = QuickCaptureParser.task(raw, now: today)
        return dayButtonOn ? day.apply(to: parsed, today: today) : parsed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("Quick capture")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Picker("Save as", selection: $kindRaw) {
                    ForEach(CaptureKind.allCases) { option in
                        Label(option.title, systemImage: option.symbol).tag(option.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("A task goes to Tasks; a note goes to today's Journal")
                Spacer(minLength: 0)
                Button(action: openPane) {
                    Label(kind == .task ? "Open Tasks" : "Open Journal", systemImage: kind.symbol)
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Image(systemName: kind == .task ? "plus.circle.fill" : "square.and.pencil")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 24)
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit(save)
                    .onChange(of: text) { _, _ in WelcomeWindow.shared.stayOpen() }
                    .accessibilityLabel(kind == .task ? "New task" : "New Journal note")
                if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    if kind == .task && !WelcomeCaptureTonight.takesReturn(text) {
                        Text(QuickCaptureParser.describe(parsedTask(text), now: today))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    // "Save run" when Return would save a run that ends tonight (WelcomeCaptureTonight.swift).
                    Button(WelcomeCaptureTonight.takesReturn(text) ? "Save run" : "Add", action: save)
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .help("Or press Return")
                }
                // Today / Tomorrow for tasks, at the right so it stays put (TapIn/WelcomeCaptureDay.swift).
                if kind == .task && dayButtonOn && !WelcomeCaptureTonight.takesReturn(text) {
                    WelcomeCaptureDayButton(day: day,
                                            typedDay: QuickCaptureParser.task(text, now: today).due != nil) {
                        day = day.next
                        focused = true
                        WelcomeWindow.shared.stayOpen()
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(focused ? 0.1 : 0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .strokeBorder(focused ? Theme.accent.opacity(0.6) : Color.clear, lineWidth: 1.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .onTapGesture { focused = true }

            // On a Sunday, "tonight" on its own shows the runs that end at midnight (WelcomeCaptureTonight.swift).
            WelcomeCaptureTonightRow(text: text, save: saveRun)

            // Saved timers ("Pasta 12 min") as one-click chips, when switched on (TapIn/WelcomeTimerChips.swift).
            WelcomeTimerChipsRow()

            // "For tomorrow: Buy milk, …" once something from here went on tomorrow's list
            // (TapIn/WelcomeCaptureTomorrow.swift).
            WelcomeCaptureTomorrowLine(addedIDs: captured.compactMap(\.taskID), today: today)

            if captured.isEmpty {
                Text("Press / to start typing. Return adds it; Esc leaves the box.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(captured.suffix(3).reversed()) { item in
                        CapturedLine(item: item) { undo(item) }
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: captured.count)
        .onReceive(NotificationCenter.default.publisher(for: .welcomeFocusCapture)) { _ in
            focused = true
        }
    }

    // MARK: Saving

    private func save() {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        // "tonight" on a Sunday saves the longest run that ends at midnight instead.
        if let run = WelcomeCaptureTonight.returnTarget(for: raw) {
            saveRun(run)
            return
        }
        switch kind {
        case .task:
            let parsed = parsedTask(raw)
            // "!" on its own isn't a task.
            guard let task = store.addTask(parsed.title, due: parsed.due, priority: parsed.starred) else { return }
            captured.append(CapturedItem(kind: .task, text: task.title,
                                         detail: "Added to Tasks. " + QuickCaptureParser.describe(parsed, now: today) + ".",
                                         taskID: task.id, noteLine: nil, day: today))
        case .note:
            let time = Date().formatted(date: .omitted, time: .shortened)
            let line = "✎ \(time): \(raw)"
            store.updateLog(today) { log in
                log.note = log.note.isEmpty ? line : log.note + "\n\n" + line
            }
            captured.append(CapturedItem(kind: .note, text: raw, detail: "Added to today's Journal at \(time).",
                                         taskID: nil, noteLine: line, day: today))
        }
        text = ""
        focused = true
        NSSound(named: "Pop")?.play()
        WelcomeWindow.shared.stayOpen()
    }

    /// Starts a block just long enough to save a run that ends tonight, then goes to the desktop
    /// like the "Again" chips. Nothing is added to Tasks or the Journal.
    private func saveRun(_ run: MenuBarTonightNames.Run) {
        guard run.canSave, !FocusTimer.shared.isActive else { return }
        MenuBarTonightNames.save(run)
        text = ""
        NSSound(named: "Pop")?.play()
        close()
    }

    /// Takes back something saved from here: deletes the task, or removes the exact line from the Journal.
    private func undo(_ item: CapturedItem) {
        if let id = item.taskID { store.deleteTask(id) }
        if let line = item.noteLine {
            store.updateLog(item.day) { log in
                for piece in ["\n\n" + line, line + "\n\n", line] {
                    if let range = log.note.range(of: piece, options: .backwards) {
                        log.note.removeSubrange(range)
                        break
                    }
                }
            }
        }
        captured.removeAll { $0.id == item.id }
        WelcomeWindow.shared.stayOpen()
    }

    private func openPane() {
        Router.shared.pane = kind == .task ? .tasks : .journal
        close()
        TapIn.openMainWindow()
    }
}

/// One line under the box: what was saved, where it went, and Undo.
private struct CapturedLine: View {
    let item: CapturedItem
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.good)
            Image(systemName: item.kind.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(item.text)
                .font(.body.weight(.medium))
                .lineLimit(1)
            Text(item.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("Undo", action: undo)
                .buttonStyle(.borderless)
                .font(.callout)
                .help(item.kind == .task ? "Delete this task" : "Take this note out of the Journal")
        }
        .accessibilityElement(children: .combine)
    }
}

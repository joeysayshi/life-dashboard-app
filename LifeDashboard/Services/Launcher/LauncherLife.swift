import SwiftUI

// MARK: - Your tasks, habits and journal from the search box (overnight, 12–13 Dec)

/// The ⌘K box already finds tasks and habits by name (they open their screen). This adds:
/// - ⌘K actions on a task row: Mark Done, Due Today, Due Tomorrow, Star / Remove Star.
/// - ⌘K actions on a habit row: Tick for Today (or Untick), and the row says whether it's done today.
/// - "todo Call the bank tomorrow" (or "task …", "add …"): adds it to Tasks, reading date words at the
///   end like the Tasks screen does.
/// - "journal Had a great walk": adds a line with the time to today's journal notes.
/// - "jot 0412 555 123": adds a line to the Today screen's Scratchpad (and switches that panel on).
/// One switch: Settings, Search, "Handy tools", "Tasks, habits and journal from the search box"
/// (UserDefaults launcher.life, on). Everything is saved on this Mac like the screens save it.
@MainActor
enum LauncherLife {
    static let key = "launcher.life"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    // MARK: Actions on existing rows

    static func taskActions(_ task: TaskItem) -> [PaletteAction] {
        guard isOn else { return [] }
        let store = AppStore.shared
        func change(_ edit: @escaping (inout TaskItem) -> Void) -> @MainActor () -> Void {
            {
                guard var copy = store.data.tasks.first(where: { $0.id == task.id }) else { return }
                edit(&copy)
                store.saveTask(copy)
            }
        }
        return [
            PaletteAction(title: "Mark Done", symbol: "checkmark.circle") {
                store.toggleTask(task.id)
                LauncherHUD.show("Done: \(task.title)", symbol: "checkmark.circle.fill")
            },
            PaletteAction(title: "Due Today", symbol: "sun.max", run: change { $0.due = Date() }),
            PaletteAction(title: "Due Tomorrow", symbol: "sunrise", run: change { $0.due = Day.adding(1, to: Date()) }),
            PaletteAction(title: task.isPriority ? "Remove Star" : "Star", symbol: task.isPriority ? "star.slash" : "star",
                          run: change { $0.isPriority.toggle() })
        ]
    }

    static func habitActions(_ habit: Habit) -> [PaletteAction] {
        guard isOn, habit.isScheduled(on: Date()) else { return [] }
        let done = habit.isDone(on: Date())
        return [PaletteAction(title: done ? "Untick for Today" : "Tick for Today", symbol: done ? "circle" : "checkmark.circle") {
            AppStore.shared.toggleHabit(habit.id, on: Date())
            LauncherHUD.show(done ? "Unticked \(habit.name)" : "Ticked \(habit.name)", symbol: "checkmark.circle.fill")
        }]
    }

    static func habitSubtitle(_ habit: Habit) -> String {
        guard isOn, habit.isScheduled(on: Date()) else { return "Habit" }
        return habit.isDone(on: Date()) ? "Habit · done today" : "Habit · not done yet today (⌘K to tick)"
    }

    // MARK: Rows from the words typed

    static func instantRows(_ text: String) -> [PaletteCommand] {
        guard isOn else { return [] }
        let (head, rest) = LauncherToolsCore.split(text.trimmingCharacters(in: .whitespaces))
        guard !rest.isEmpty else { return [] }
        switch head.lowercased() {
        case "todo", "task", "add":
            let read = TasksMore.split(rest)
            let when = read.due.map { Day.relativeLabel($0) } ?? "no date"
            return [PaletteCommand(id: "life.task", title: "Add Task: \(read.title)", subtitle: "Due \(when.lowercased())",
                                   symbol: "plus.circle.fill", group: "Tasks", accessory: "Tasks", verb: "Add", remember: false) {
                if AppStore.shared.addTask(read.title, due: read.due) != nil {
                    LauncherHUD.show("Added to Tasks", symbol: "checklist")
                }
            }]
        case "journal", "diary":
            return [PaletteCommand(id: "life.journal", title: "Add to Today's Journal", subtitle: rest,
                                   symbol: "book.fill", group: "Journal", accessory: "Journal", verb: "Add", remember: false) {
                let stamp = Date().formatted(date: .omitted, time: .shortened)
                AppStore.shared.updateLog(Date()) { log in
                    let line = "\(stamp): \(rest)"
                    log.note = log.note.isEmpty ? line : log.note + "\n\n" + line
                }
                LauncherHUD.show("Added to today's journal", symbol: "book.fill")
            }]
        case "jot", "scratch":
            return [PaletteCommand(id: "life.jot", title: "Jot on the Scratchpad", subtitle: rest,
                                   symbol: "note.text", group: "Scratchpad", accessory: "Today", verb: "Jot", remember: false) {
                let defaults = UserDefaults.standard
                let old = defaults.string(forKey: TodayExtras.scratchTextKey) ?? ""
                defaults.set(old.isEmpty ? rest : old + "\n" + rest, forKey: TodayExtras.scratchTextKey)
                defaults.set(true, forKey: TodayExtras.scratchKey)
                LauncherHUD.show("On the Today screen's Scratchpad", symbol: "note.text")
            }]
        default:
            return []
        }
    }
}

/// Settings, Search, "Handy tools".
struct LauncherLifeSettings: View {
    @AppStorage(LauncherLife.key) private var isOn = true

    var body: some View {
        Toggle("Tasks, habits and journal from the search box", isOn: $isOn)
        Text("\u{201C}todo Call the bank tomorrow\u{201D} adds a task, \u{201C}journal …\u{201D} adds to today's journal, \u{201C}jot …\u{201D} adds to the Today screen's Scratchpad. On a task, ⌘K offers Mark Done, Due Today and Star; on a habit, Tick for Today.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}

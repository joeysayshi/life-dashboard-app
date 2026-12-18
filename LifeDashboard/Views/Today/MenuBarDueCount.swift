import SwiftUI
import Combine

// MARK: - The "due today" count beside the menu bar icon

/// Due count beside the menu bar icon (daily feature, 29 Nov, the next step on from "Due today" in
/// the menu bar panel): a small checklist and a number next to the menu bar icon for how many things
/// are due today or overdue, so you can see it without opening the panel. When any of them are
/// overdue the checklist turns into an exclamation mark. It counts the same things as the panel's
/// "Due today" block ("3 left, 1 overdue"), following that block's "Include Apple Reminders" and
/// "Include tasks from the Tasks screen" switches, so the two always agree. "Only count what's
/// overdue" keeps the number for things that are late. Nothing shows when the count is 0, and it
/// steps aside while a focus block or a "Leave in…" countdown has the menu bar.
///
/// It reads again when tasks change, when Reminders change (RemindersStore already follows the
/// Reminders app and the iPhone), when a switch changes and once a minute (so "overdue" and a new day
/// catch up on their own). Reminders are only read when Life Dashboard already has Reminders access;
/// this never asks. Off at first. Mac-only settings in UserDefaults: menuBar.dueCount (off) and
/// menuBar.dueCount.overdueOnly (off); switches in Settings, General, "Menu bar panel", and in the
/// panel's "Due today" right-click menu. Nothing is changed, saved or sent anywhere.
@MainActor
final class MenuBarDueCount: ObservableObject {
    static let shared = MenuBarDueCount()

    static let onKey = "menuBar.dueCount"
    static let overdueOnlyKey = "menuBar.dueCount.overdueOnly"

    /// The count beside the icon (off at first).
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: Self.onKey); refresh() } }
    /// Only count what's overdue (off at first).
    @Published var overdueOnly: Bool { didSet { defaults.set(overdueOnly, forKey: Self.overdueOnlyKey); refresh() } }
    /// Due today and overdue, as counted; 0 hides it.
    @Published private(set) var count = 0
    /// How many of those are overdue, for the exclamation mark.
    @Published private(set) var overdue = 0

    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var bag = Set<AnyCancellable>()

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [Self.onKey: false, Self.overdueOnlyKey: false])
        isOn = d.bool(forKey: Self.onKey)
        overdueOnly = d.bool(forKey: Self.overdueOnlyKey)

        let ticker = Timer(timeInterval: 60, repeats: true) { _ in
            Task { @MainActor in MenuBarDueCount.shared.refresh() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
        // A task added, ticked or moved anywhere (Tasks screen, Joey, the panel, the iPhone).
        AppStore.shared.$data
            .map(\.tasks)
            .removeDuplicates()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { _ in Task { @MainActor in MenuBarDueCount.shared.refresh() } }
            .store(in: &bag)
        // Reminders read again (RemindersStore follows the Reminders app and the iPhone by itself).
        RemindersStore.shared.$pending
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { _ in Task { @MainActor in MenuBarDueCount.shared.refresh() } }
            .store(in: &bag)
        // The panel's "Include Apple Reminders" / "Include tasks" switches.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { _ in Task { @MainActor in MenuBarDueCount.shared.refresh() } }
            .store(in: &bag)
        refresh()
    }

    /// The panel's own switches, so the number matches its "Due today" block.
    private var withReminders: Bool { defaults.object(forKey: MenuBarDue.remindersKey) as? Bool ?? true }
    private var withTasks: Bool { defaults.object(forKey: MenuBarDue.tasksKey) as? Bool ?? false }

    /// Counts again. Cheap: a pass over open tasks and the reminders already in memory.
    func refresh(now: Date = Date()) {
        var due = 0
        var late = 0
        if isOn {
            let tomorrow = Day.adding(1, to: Day.start(now))
            if withTasks {
                for task in AppStore.shared.data.tasks where !task.isDone {
                    guard let day = task.due, day < tomorrow || task.isOverdue else { continue }
                    due += 1
                    if task.isOverdue { late += 1 }
                }
            }
            let store = RemindersStore.shared
            if withReminders, store.access == .granted {
                for item in store.pending {
                    guard let day = item.due, day < tomorrow || item.isOverdue else { continue }
                    due += 1
                    if item.isOverdue { late += 1 }
                }
            }
        }
        let shown = overdueOnly ? late : due
        if count != shown { count = shown }
        if overdue != late { overdue = late }
    }

    /// For VoiceOver and the settings line: "3 due today, 1 overdue".
    var phrase: String {
        if count == 0 { return overdueOnly ? "Nothing overdue" : "Nothing due today" }
        if overdueOnly { return "\(count) overdue" }
        return "\(count) due today" + (overdue > 0 ? ", \(overdue) overdue" : "")
    }
}

/// The checklist (or exclamation mark) and the number beside the menu bar icon, in MenuBarLabel.
struct MenuBarDueCountView: View {
    @ObservedObject private var due = MenuBarDueCount.shared

    var body: some View {
        if due.isOn && due.count > 0 {
            HStack(spacing: 1) {
                Image(systemName: due.overdue > 0 ? "exclamationmark.circle" : "checklist")
                Text("\(due.count)")
                    .monospacedDigit()
            }
            .accessibilityLabel(due.phrase)
        }
    }
}

/// The switches, in Settings, General, "Menu bar panel" (under the "Due today" ones).
struct MenuBarDueCountSettings: View {
    @ObservedObject private var due = MenuBarDueCount.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Count beside the menu bar icon: how many are due today and overdue", isOn: $due.isOn)
                .help("A small checklist and a number next to the menu bar icon; it turns into an exclamation mark when something is overdue. It counts the same things as Due today in the panel (its Reminders and Tasks switches above), and hides while the focus timer runs or when nothing is due.")
            if due.isOn {
                Toggle("Only count what's overdue", isOn: $due.overdueOnly)
                    .help("The number only shows once something is late.")
                    .padding(.leading, 20)
                Text("Now: \(due.phrase).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
            }
        }
    }
}

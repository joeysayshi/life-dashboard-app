import SwiftUI

// MARK: - What's due today on the welcome screen

/// "Due today" on the welcome screen (daily feature, 29 Nov, the next step on from asking Joey
/// "what's due today?"): a small numbered list under Today's habits with everything due today and
/// anything overdue, from both the Tasks screen and Apple Reminders, overdue first, then by time.
/// Each line has a tick (click again to take it back) and a "Tomorrow" button that moves its due
/// date to tomorrow (keeping a reminder's time), with Undo on the line straight after.
///
/// Tasks come from AppStore (so a tick or a move syncs like any change on the Tasks screen).
/// Reminders are read through RemindersStore only when Life Dashboard already has Reminders access;
/// the welcome screen never asks for it. Nothing new is sent anywhere.
/// Switches on the Tap In screen, "Customise the welcome screen", under "Today's habits":
/// UserDefaults welcome.due (on) and welcome.due.reminders (on).
@MainActor
final class WelcomeDue: ObservableObject {
    static let shared = WelcomeDue()

    nonisolated static let key = "welcome.due"
    nonisolated static let remindersKey = "welcome.due.reminders"

    /// No more than this many lines, so the welcome screen stays tidy.
    static let limit = 8

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var includesReminders: Bool { UserDefaults.standard.object(forKey: remindersKey) as? Bool ?? true }

    /// One line: a task or a reminder that's due today or overdue.
    struct Item: Identifiable, Equatable {
        enum Origin: Equatable {
            case task(UUID)
            case reminder(String)
        }
        var origin: Origin
        var title: String
        var due: Date
        var hasTime: Bool
        /// "Tasks" or the Reminders list's name.
        var place: String
        var color: Color
        var overdue: Bool

        var id: String {
            switch origin {
            case .task(let id): return "t:" + id.uuidString
            case .reminder(let id): return "r:" + id
            }
        }

        var isReminder: Bool {
            if case .reminder = origin { return true }
            return false
        }
    }

    /// What happened to a line since the welcome screen opened.
    enum Change: Equatable {
        case ticked
        /// Moved to tomorrow; keeps the old date so Undo can put it back.
        case moved(fromDue: Date, fromHasTime: Bool, toDue: Date)
    }

    /// The lines shown, fixed when the welcome screen opens (ticked and moved ones stay, so they can be undone).
    @Published private(set) var items: [Item] = []
    /// Everything due, before the limit, for "And 3 more".
    @Published private(set) var total = 0
    @Published private(set) var changes: [String: Change] = [:]
    /// "Today" for this welcome screen, so a line never jumps day while it's open.
    private(set) var today = Date()

    /// The switches this copy follows: the welcome screen's, or the Today panel's (Views/Today/TodayDue.swift).
    let enabledKey: String
    let remindersKeyName: String
    /// Only the Today panel can leave tasks out (they're already in its "Today's list").
    let tasksKeyName: String?
    /// Whether tasks are in before that switch is ever touched (off for the menu bar panel).
    let tasksByDefault: Bool

    private init(enabledKey: String = WelcomeDue.key, remindersKey: String = WelcomeDue.remindersKey, tasksKey: String? = nil,
                 tasksByDefault: Bool = true) {
        self.enabledKey = enabledKey
        self.remindersKeyName = remindersKey
        self.tasksKeyName = tasksKey
        self.tasksByDefault = tasksByDefault
    }

    /// The same list as a small panel on the Today screen, with its own switches (daily feature, 29 Nov).
    static let onToday = WelcomeDue(enabledKey: TodayDue.key, remindersKey: TodayDue.remindersKey, tasksKey: TodayDue.tasksKey)

    /// The same list in the menu bar panel, top three lines (daily feature, 29 Nov; Views/Today/MenuBarDue.swift).
    /// Tasks are off at first there, since the panel's "Today's list" already shows them.
    static let onMenuBar = WelcomeDue(enabledKey: MenuBarDue.key, remindersKey: MenuBarDue.remindersKey,
                                      tasksKey: MenuBarDue.tasksKey, tasksByDefault: false)

    /// The same list for the morning "Due today" notification and its Tick / Tomorrow buttons
    /// (daily feature, 29 Nov; Views/Today/DueMorning.swift). Its on switch is off at first (registered there).
    static let onNotification = WelcomeDue(enabledKey: DueMorning.onKey, remindersKey: DueMorning.remindersKey,
                                           tasksKey: DueMorning.tasksKey)

    /// The same list for Joey reading it out loud when you tap in in the morning (daily feature, 29 Nov;
    /// TapIn/SpokenDue.swift). Its on switch is off at first (registered there).
    static let onGreeting = WelcomeDue(enabledKey: SpokenDue.onKey, remindersKey: SpokenDue.remindersKey,
                                       tasksKey: SpokenDue.tasksKey)

    /// The same list as a count under the lock screen's clock while you're away (daily feature, 29 Nov;
    /// TapIn/LockDue.swift). It only reads; nothing can be ticked from the lock.
    static let onLock = WelcomeDue(enabledKey: LockDue.key, remindersKey: LockDue.remindersKey,
                                   tasksKey: LockDue.tasksKey)

    /// The same list for the Mac screen web page's "✓ 3" button (daily feature, 29 Nov;
    /// Services/RemoteDue.swift). Its on switch is off at first (RemoteDue reads it before using this).
    static let onBrowser = WelcomeDue(enabledKey: RemoteDue.key, remindersKey: RemoteDue.remindersKey,
                                      tasksKey: RemoteDue.tasksKey)

    /// This copy's own switches.
    var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    var withReminders: Bool { UserDefaults.standard.object(forKey: remindersKeyName) as? Bool ?? true }
    var withTasks: Bool {
        guard let tasksKeyName else { return true }
        return UserDefaults.standard.object(forKey: tasksKeyName) as? Bool ?? tasksByDefault
    }

    // MARK: Reading

    /// Called each time the welcome screen opens: starts again from what's due now.
    func refresh() {
        today = Date()
        changes = [:]
        rebuild()
        loadReminders()
    }

    /// Reads what's due again without forgetting ticks and moves (for the Today panel, which stays open
    /// all day). On a new day it starts again like refresh().
    func reload() {
        guard Day.isSameDay(today, Date()) else {
            refresh()
            return
        }
        rebuild()
        loadReminders()
    }

    /// Asks Reminders for its latest, then reads again.
    private func loadReminders() {
        guard enabled, withReminders else { return }
        let store = RemindersStore.shared
        // Only when Reminders access is already allowed; the welcome screen never asks for it.
        guard store.access == .granted else { return }
        Task { @MainActor in
            await store.load()
            self.rebuild()
        }
    }

    /// Reads what's due again, keeping lines that were ticked or moved here in their place.
    private func rebuild() {
        guard enabled else {
            items = []; total = 0
            return
        }
        let tomorrow = Day.adding(1, to: Day.start(today))
        var found: [Item] = []
        for task in AppStore.shared.data.tasks where withTasks && !task.isDone {
            guard let due = task.due, due < tomorrow || task.isOverdue else { continue }
            found.append(Item(origin: .task(task.id), title: task.title, due: due, hasTime: false,
                              place: "Tasks", color: task.area?.color ?? Theme.accent, overdue: task.isOverdue))
        }
        let store = RemindersStore.shared
        if withReminders, store.access == .granted {
            for item in store.pending {
                guard let due = item.due, due < tomorrow || item.isOverdue else { continue }
                found.append(Item(origin: .reminder(item.id), title: item.title, due: due, hasTime: item.hasTime,
                                  place: item.listName.isEmpty ? "Reminders" : item.listName,
                                  color: item.color, overdue: item.isOverdue))
            }
        }
        // A line ticked here but un-ticked somewhere else (the Tasks or Reminders screen) is to do again.
        for (id, change) in changes where change == .ticked && found.contains(where: { $0.id == id }) {
            changes[id] = nil
        }
        // Lines already ticked or moved stay where they were, so Undo is still there.
        for old in items where changes[old.id] != nil && !found.contains(where: { $0.id == old.id }) {
            found.append(old)
        }
        found.sort(by: WelcomeDue.order)
        total = found.count
        items = Array(found.prefix(WelcomeDue.limit))
    }

    /// Overdue first, then soonest, then by name (the same order as Joey's "what's due today?").
    private static func order(_ a: Item, _ b: Item) -> Bool {
        if a.overdue != b.overdue { return a.overdue }
        let first = a.hasTime ? a.due : Day.start(a.due)
        let second = b.hasTime ? b.due : Day.start(b.due)
        if first != second { return first < second }
        return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
    }

    /// Lines still to do (not ticked or moved here).
    var leftCount: Int { max(0, total - changes.count) }

    // MARK: Ticking

    /// Ticks a line off, or takes the tick back.
    func toggle(_ item: Item) {
        if changes[item.id] == .ticked {
            untick(item)
        } else if changes[item.id] == nil {
            tick(item)
        }
    }

    private func tick(_ item: Item) {
        switch item.origin {
        case .task(let id):
            guard AppStore.shared.data.tasks.contains(where: { $0.id == id && !$0.isDone }) else { return }
            AppStore.shared.toggleTask(id)
        case .reminder(let id):
            let store = RemindersStore.shared
            guard let reminder = store.pending.first(where: { $0.id == id }) else { return }
            store.setDone(reminder, true)
            guard !store.pending.contains(where: { $0.id == id }) else { return }
        }
        changes[item.id] = .ticked
    }

    private func untick(_ item: Item) {
        switch item.origin {
        case .task(let id):
            if AppStore.shared.data.tasks.contains(where: { $0.id == id && $0.isDone }) {
                AppStore.shared.toggleTask(id)
            }
        case .reminder(let id):
            let store = RemindersStore.shared
            if let reminder = store.done.first(where: { $0.id == id }) {
                store.setDone(reminder, false)
            }
        }
        changes[item.id] = nil
    }

    // MARK: Moving to tomorrow

    /// Tomorrow at the same time for a reminder with a time; tomorrow for everything else.
    /// A task keeps whatever time of day the Tasks screen stored with its date.
    private func tomorrowDue(for item: Item) -> Date {
        let tomorrow = Day.adding(1, to: Day.start(Date()))
        if item.isReminder {
            guard item.hasTime else { return tomorrow }
            let parts = Day.calendar.dateComponents([.hour, .minute], from: item.due)
            return Day.calendar.date(bySettingHour: parts.hour ?? 9, minute: parts.minute ?? 0, second: 0, of: tomorrow) ?? tomorrow
        }
        return tomorrow.addingTimeInterval(item.due.timeIntervalSince(Day.start(item.due)))
    }

    /// Moves a line's due date to tomorrow.
    func moveToTomorrow(_ item: Item) {
        guard changes[item.id] == nil else { return }
        let target = tomorrowDue(for: item)
        guard setDue(item, from: item.due, to: target, hasTime: item.hasTime) else { return }
        changes[item.id] = .moved(fromDue: item.due, fromHasTime: item.hasTime, toDue: target)
    }

    /// Puts a moved line back on its old date.
    func undoMove(_ item: Item) {
        guard case .moved(let fromDue, let fromHasTime, let toDue) = changes[item.id] else { return }
        guard setDue(item, from: toDue, to: fromDue, hasTime: fromHasTime) else { return }
        changes[item.id] = nil
    }

    /// Changes the due date in Tasks or Reminders; false when it couldn't.
    private func setDue(_ item: Item, from current: Date, to due: Date, hasTime: Bool) -> Bool {
        switch item.origin {
        case .task(let id):
            guard var task = AppStore.shared.data.tasks.first(where: { $0.id == id && !$0.isDone }) else { return false }
            task.due = due
            AppStore.shared.saveTask(task)
            return true
        case .reminder(let id):
            let store = RemindersStore.shared
            guard store.access == .granted,
                  var reminder = store.pending.first(where: { $0.id == id }) else { return false }
            // The store may not have reloaded since the last move, so it's told the date it has now.
            reminder.due = current
            return store.update(reminder, title: reminder.title, listID: reminder.listID, due: due, hasTime: hasTime,
                                priority: reminder.priority, notes: reminder.notes)
        }
    }
}

// MARK: - The block

/// The "Due today" list under Today's habits. Shows nothing when nothing is due or overdue.
struct WelcomeDueRow: View {
    @ObservedObject private var due = WelcomeDue.shared
    /// Closes the welcome screen (used by "Open Tasks").
    let close: () -> Void

    /// True when the block has something to show.
    @MainActor static func shows() -> Bool {
        WelcomeDue.isOn && !WelcomeDue.shared.items.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Due today")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                let overdue = due.items.filter { $0.overdue && due.changes[$0.id] == nil }.count
                Text(due.leftCount == 0 ? "All done" : "\(due.leftCount) to do" + (overdue > 0 ? ", \(overdue) overdue" : ""))
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(due.leftCount == 0 ? Theme.good : (overdue > 0 ? Theme.warn : Color.secondary))
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
                Button {
                    Router.shared.pane = .tasks
                    close()
                    TapIn.openMainWindow()
                } label: {
                    Label("Open Tasks", systemImage: Pane.tasks.symbol)
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("See every task on the Tasks screen")
            }
            VStack(spacing: 6) {
                ForEach(Array(due.items.enumerated()), id: \.element.id) { index, item in
                    WelcomeDueLine(number: index + 1, item: item, change: due.changes[item.id])
                }
            }
            if due.total > due.items.count {
                Text("And \(due.total - due.items.count) more on the Tasks and Reminders screens.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: due.changes)
    }
}

/// One numbered line: tick, number, title, where it lives and its time, and "Tomorrow".
/// Also used by the Today screen's "Due today" panel (compact: the details go under the title).
struct WelcomeDueLine: View {
    let number: Int
    let item: WelcomeDue.Item
    let change: WelcomeDue.Change?
    var model: WelcomeDue = .shared
    var compact = false
    @State private var hovering = false

    var body: some View {
        let ticked = change == .ticked
        let moved: Date? = {
            if case .moved(_, _, let to) = change { return to }
            return nil
        }()
        HStack(spacing: 10) {
            CheckCircle(isOn: ticked, color: item.color, size: compact ? 18 : 20) {
                withAnimation(.spring(duration: 0.3)) { model.toggle(item) }
            }
            .disabled(moved != nil)
            .opacity(moved != nil ? 0.35 : 1)
            .help(ticked ? "Done. Click to undo." : "Tick off")
            Text("\(number).")
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 20, alignment: .trailing)
            if compact {
                VStack(alignment: .leading, spacing: 1) {
                    title(ticked: ticked, moved: moved)
                    detailText(moved: moved).font(.caption)
                }
            } else {
                title(ticked: ticked, moved: moved)
                detailText(moved: moved).font(.callout)
            }
            Spacer(minLength: 8)
            if moved != nil {
                Button("Undo") {
                    withAnimation(.easeOut(duration: 0.2)) { model.undoMove(item) }
                }
                .buttonStyle(.borderless)
                .font(.callout)
                .help("Put it back on its old date")
            } else if !ticked {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { model.moveToTomorrow(item) }
                } label: {
                    Label("Tomorrow", systemImage: "arrow.turn.up.right")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .opacity(hovering ? 1 : 0.7)
                .help(item.isReminder && item.hasTime
                      ? "Move it to tomorrow at \(item.due.formatted(date: .omitted, time: .shortened))"
                      : "Move it to tomorrow")
            }
        }
        .padding(.horizontal, compact ? 10 : 14)
        .padding(.vertical, compact ? 6 : 8)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.08 : 0.04))
        )
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(number). \(item.title), \(detail(moved: moved))")
    }

    private func title(ticked: Bool, moved: Date?) -> some View {
        Text(item.title)
            .font(compact ? .callout.weight(.medium) : .body.weight(.medium))
            .lineLimit(1)
            .strikethrough(ticked || moved != nil, color: .secondary)
            .foregroundStyle(ticked || moved != nil ? Color.secondary : Color.primary)
    }

    private func detailText(moved: Date?) -> some View {
        Text(detail(moved: moved))
            .lineLimit(1)
            .foregroundStyle(item.overdue && change == nil ? Theme.warn : Color.secondary)
    }

    /// "Tasks", "Errands · 5:00 pm", "Bills · overdue since yesterday", "Moved to tomorrow".
    private func detail(moved: Date?) -> String {
        if let moved {
            return "Moved to \(Day.relativePhrase(moved))"
                + (item.isReminder && item.hasTime ? ", \(moved.formatted(date: .omitted, time: .shortened))" : "")
        }
        let time = item.due.formatted(date: .omitted, time: .shortened)
        if item.overdue {
            let since = Day.isSameDay(item.due, Date()) ? time : Day.relativePhrase(item.due)
            return "\(item.place) · overdue since \(since)"
        }
        return item.hasTime ? "\(item.place) · \(time)" : item.place
    }
}

// MARK: - Switches

/// The "Due today" switches inside "Customise the welcome screen", under "Today's habits".
struct WelcomeDueSettings: View {
    @AppStorage(WelcomeDue.key) private var isOn = true
    @AppStorage(WelcomeDue.remindersKey) private var reminders = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                Label("Show what's due today, with a tick and Tomorrow on each", systemImage: "checklist")
            }
            .help("Tasks due today and anything overdue, as a numbered list under the habits. Tick one off, or move it to tomorrow (Undo puts it back).")
            if isOn {
                Toggle(isOn: $reminders) {
                    Label("Include Apple Reminders", systemImage: "list.bullet.rectangle")
                }
                .help("Adds reminders due today and overdue ones from every list. Needs Reminders allowed for Life Dashboard (on the Reminders screen); the welcome screen never asks for it.")
                .padding(.leading, 22)
            }
        }
        .onChange(of: isOn) { _, _ in WelcomeDue.shared.refresh() }
        .onChange(of: reminders) { _, _ in WelcomeDue.shared.refresh() }
    }
}

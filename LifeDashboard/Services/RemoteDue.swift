import SwiftUI

// MARK: - "Due today" on the iPhone's Mac screen (the web page)

/// "Due today" on the Mac screen web page (daily feature, 29 Nov, the same list as the welcome
/// screen's, the Today panel's, the menu bar's and the lock screen's): a small "✓ 3" button in the
/// page's top bar says how many things are still due today and overdue. Tapping it opens a short
/// list of the top three, each with a tick (tap again to take it back), so the list can be checked
/// from the phone while you're away from the desk.
///
/// A paired browser could only see and control the screen before this. These three methods
/// (due.get, due.tick, due.untick) are the only extra things it can ask for, and only while
/// "Due today on the Mac screen web page" is on (UserDefaults remote.due, off at first). They go
/// through exactly the same pairing key, replay guard and sealed answers as the screen itself;
/// nothing new goes online, and nothing here touches Tap In, the lock or the password check.
/// Ticking can be switched off on its own (remote.due.tick, on) so the page only reads.
///
/// It uses its own copy of the list (WelcomeDue.onBrowser in TapIn/WelcomeDue.swift). Reminders
/// are only read when Life Dashboard already has Reminders access; the page never asks for it.
/// Switches in Settings, iPhone, "Web page", and Settings, General, "Due today":
/// remote.due (off), remote.due.tick (on), remote.due.reminders (on), remote.due.tasks (on).
///
/// "Tomorrow" on the page (daily feature, 29 Nov, like the menu bar panel's small arrow): each
/// line also has an arrow that moves its due date to tomorrow (a reminder keeps its time), and
/// tapping it again puts it back. That's two more methods, due.later and due.unlater, with the
/// same rules as ticking: only while the page's list is on, only for a line the page was shown,
/// and only while "Let the page move things to tomorrow" is on (remote.due.move, on).
///
/// "Add" on the page (daily feature, 29 Nov): a small box at the bottom of the list adds something
/// for today from the phone, without opening the Mac's screen. It goes into the Tasks screen (due
/// today) or, if you pick it, your default Apple Reminders list (due today, no time). One more
/// method, due.add, with the same rules: only while the page's list is on and only while
/// "Let the page add things for today" is on (remote.due.add, on). Titles are trimmed to one line
/// of at most 200 characters. Reminders are only used when access is already allowed.
///
/// "Today" or "Tomorrow" on the add box (daily feature, 29 Nov, Joey's request): a small choice
/// beside "Add" puts the new thing on tomorrow's list instead (a task due tomorrow, or a reminder
/// due tomorrow with no time). It's the same due.add method with day = "tomorrow", and only
/// while "Let the page add things for tomorrow too" is on (remote.due.addTomorrow, on). Anything
/// else in day means today, so older pages work exactly as before.
@MainActor
enum RemoteDue {
    nonisolated static let key = "remote.due"
    nonisolated static let tickKey = "remote.due.tick"
    nonisolated static let remindersKey = "remote.due.reminders"
    nonisolated static let tasksKey = "remote.due.tasks"
    nonisolated static let moveKey = "remote.due.move"
    nonisolated static let addKey = "remote.due.add"
    /// "tasks" (the Tasks screen) or "reminders" (the default Reminders list).
    nonisolated static let addToKey = "remote.due.addTo"
    nonisolated static let addTomorrowKey = "remote.due.addTomorrow"

    /// The longest title the page can add.
    static let longestTitle = 200

    /// The page shows this many lines; the rest are "and 2 more".
    static let shown = 3

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
    static var canTick: Bool { UserDefaults.standard.object(forKey: tickKey) as? Bool ?? true }
    static var canMove: Bool { UserDefaults.standard.object(forKey: moveKey) as? Bool ?? true }
    static var canAdd: Bool { UserDefaults.standard.object(forKey: addKey) as? Bool ?? true }
    static var canAddTomorrow: Bool { UserDefaults.standard.object(forKey: addTomorrowKey) as? Bool ?? true }
    static var addsToReminders: Bool { UserDefaults.standard.string(forKey: addToKey) == "reminders" }

    /// One line on the page.
    struct Line: Codable, Equatable {
        var id: String
        var title: String
        /// "Errands", "Tasks" (where it lives).
        var place: String
        /// "overdue", "3:00 pm" or "today".
        var when: String
        var overdue: Bool
    }

    /// What the page gets back. When the switch is off only on = false is sent, nothing else.
    struct Answer: Codable, Equatable {
        var on: Bool
        var left: Int = 0
        var overdue: Int = 0
        /// "3 due today · 1 overdue", or "Nothing due today".
        var summary: String = ""
        var lines: [Line] = []
        var more: Int = 0
        var canTick: Bool = false
        /// The page may move lines to tomorrow (remote.due.move).
        var canMove: Bool = false
        /// The page may add things for today (remote.due.add).
        var canAdd: Bool = false
        /// The add box may put things on tomorrow's list too (remote.due.addTomorrow).
        var canAddTomorrow: Bool = false
        /// After due.add: the new line, when it's on the list the page can change.
        var added: Line? = nil
        /// After due.add: "Added to Tasks for today."
        var addedNote: String? = nil
    }

    /// The three methods the page uses. Returns nil for any other method.
    static func handle(_ method: String, _ params: JSONValue) async throws -> JSONValue? {
        switch method {
        case "due.get":
            let fresh = await answer(freshen: true)
            return try JSONValue.from(fresh)
        case "due.tick", "due.untick":
            guard isOn else { return try JSONValue.from(Answer(on: false)) }
            guard canTick else { throw LinkError("Ticking from the web page is switched off on the Mac.") }
            let id = params["id"]?.string ?? ""
            let due = WelcomeDue.onBrowser
            // Only a line the page was actually shown can be changed.
            guard let item = due.items.first(where: { $0.id == id }) else {
                throw LinkError("That one isn't on today's list any more.")
            }
            let ticked = due.changes[id] == .ticked
            if method == "due.tick", due.changes[id] == nil {
                due.toggle(item)
                guard due.changes[id] == .ticked else { throw LinkError("Couldn't tick that off on the Mac.") }
            } else if method == "due.untick", ticked {
                due.toggle(item)
            }
            let now = await answer(freshen: false)
            return try JSONValue.from(now)
        case "due.later", "due.unlater":
            guard isOn else { return try JSONValue.from(Answer(on: false)) }
            guard canMove else { throw LinkError("Moving things from the web page is switched off on the Mac.") }
            let id = params["id"]?.string ?? ""
            let due = WelcomeDue.onBrowser
            // Only a line the page was actually shown can be changed.
            guard let item = due.items.first(where: { $0.id == id }) else {
                throw LinkError("That one isn't on today's list any more.")
            }
            if method == "due.later" {
                if due.changes[id] == nil {
                    due.moveToTomorrow(item)
                    guard due.changes[id] != nil else { throw LinkError("Couldn't move that to tomorrow on the Mac.") }
                }
            } else if case .moved = due.changes[id] {
                due.undoMove(item)
                guard due.changes[id] == nil else { throw LinkError("Couldn't put that back on the Mac.") }
            }
            let now = await answer(freshen: false)
            return try JSONValue.from(now)
        case "due.add":
            guard isOn else { return try JSONValue.from(Answer(on: false)) }
            guard canAdd else { throw LinkError("Adding things from the web page is switched off on the Mac.") }
            let title = cleanTitle(params["title"]?.string ?? "")
            guard !title.isEmpty else { throw LinkError("Type what to add first.") }
            let forTomorrow = params["day"]?.string == "tomorrow"
            if forTomorrow, !canAddTomorrow {
                throw LinkError("Adding things for tomorrow from the web page is switched off on the Mac.")
            }
            let day = forTomorrow ? Day.adding(1, to: Date()) : Date()
            let dayWord = forTomorrow ? "tomorrow" : "today"
            let due = WelcomeDue.onBrowser
            let before = Set(due.items.map(\.id))
            var newID: String?
            let note: String
            if addsToReminders {
                let store = RemindersStore.shared
                // Only when Reminders access is already allowed; the page never asks for it.
                guard store.access == .granted else {
                    throw LinkError("Reminders isn't allowed for Life Dashboard on the Mac. Allow it on the Reminders screen, or add to Tasks instead.")
                }
                guard store.add(title: title, listID: nil, due: Day.start(day), hasTime: false) else {
                    throw LinkError("Couldn't add that to Reminders on the Mac.")
                }
                await store.load()
                note = "Added to Reminders for \(dayWord)."
            } else {
                guard let task = AppStore.shared.addTask(title, due: day) else {
                    throw LinkError("Couldn't add that on the Mac.")
                }
                newID = "t:" + task.id.uuidString
                note = "Added to Tasks for \(dayWord)."
            }
            var now = await answer(freshen: true)
            // The new line, so the page can show it (and tick or move it) even when it's past the top three.
            // Something for tomorrow isn't on today's list, so the page only shows the note.
            let item: WelcomeDue.Item? = forTomorrow ? nil : due.items.first(where: { item in
                if let newID { return item.id == newID }
                return item.isReminder && !before.contains(item.id) && item.title == title
            })
            if let item, due.changes[item.id] == nil {
                now.added = Line(id: item.id, title: item.title, place: item.place, when: when(item), overdue: item.overdue)
            }
            now.addedNote = note
            return try JSONValue.from(now)
        default:
            return nil
        }
    }

    /// One line, no extra spaces, at most longestTitle characters.
    private static func cleanTitle(_ text: String) -> String {
        let oneLine = text.components(separatedBy: .newlines).joined(separator: " ")
            .components(separatedBy: .controlCharacters).joined()
            .trimmingCharacters(in: .whitespaces)
        return String(oneLine.prefix(longestTitle)).trimmingCharacters(in: .whitespaces)
    }

    /// Reads the list (again, when asked) and turns it into the page's answer.
    private static func answer(freshen: Bool) async -> Answer {
        guard isOn else { return Answer(on: false) }
        let due = WelcomeDue.onBrowser
        if freshen {
            // Waits for Reminders' latest so the count is right, but only when access is already allowed.
            let store = RemindersStore.shared
            if due.withReminders, store.access == .granted { await store.load() }
            due.reload()
        }
        let open: [WelcomeDue.Item] = due.items.filter { due.changes[$0.id] == nil }
        let left = due.leftCount
        let overdue = open.filter(\.overdue).count
        var parts: [String] = []
        if left - overdue > 0 { parts.append("\(left - overdue) due today") }
        if overdue > 0 { parts.append("\(overdue) overdue") }
        let lines: [Line] = open.prefix(shown).map { item in
            Line(id: item.id, title: item.title, place: item.place, when: when(item), overdue: item.overdue)
        }
        return Answer(on: true, left: left, overdue: overdue,
                      summary: parts.isEmpty ? "Nothing due today" : parts.joined(separator: " · "),
                      lines: Array(lines), more: max(0, left - lines.count), canTick: canTick, canMove: canMove,
                      canAdd: canAdd, canAddTomorrow: canAdd && canAddTomorrow)
    }

    private static let timeFormat: DateFormatter = {
        let format = DateFormatter()
        format.dateStyle = .none
        format.timeStyle = .short
        return format
    }()

    private static func when(_ item: WelcomeDue.Item) -> String {
        if item.overdue { return "overdue" }
        return item.hasTime ? timeFormat.string(from: item.due) : "today"
    }
}

/// The switches, in Settings, iPhone, "Web page" and Settings, General, "Due today".
struct RemoteDueSettings: View {
    @AppStorage(RemoteDue.key) private var isOn = false
    @AppStorage(RemoteDue.tickKey) private var tick = true
    @AppStorage(RemoteDue.moveKey) private var move = true
    @AppStorage(RemoteDue.addKey) private var add = true
    @AppStorage(RemoteDue.addToKey) private var addTo = "tasks"
    @AppStorage(RemoteDue.addTomorrowKey) private var addTomorrow = true
    @AppStorage(RemoteDue.remindersKey) private var reminders = true
    @AppStorage(RemoteDue.tasksKey) private var tasks = true

    var body: some View {
        Group {
            Toggle("Due today on the Mac screen web page: a count and the top three, with a tick", isOn: $isOn)
                .help("A \u{201C}✓ 3\u{201D} button in the web page's top bar opens what's due today and overdue. Off at first.")
            if isOn {
                Toggle("Let the page tick things off", isOn: $tick)
                    .help("Off: the page can't tick things off.")
                Toggle("Let the page move things to tomorrow", isOn: $move)
                    .help("An arrow on each line moves it to tomorrow (a reminder keeps its time); tap it again to put it back.")
                Toggle("Let the page add things for today", isOn: $add)
                    .help("A small box at the bottom of the page's list adds something due today.")
                if add {
                    Toggle("Let the page add things for tomorrow too", isOn: $addTomorrow)
                        .help("A small Today / Tomorrow choice beside Add on the page.")
                    Picker("Add them to", selection: $addTo) {
                        Text("Tasks").tag("tasks")
                        Text("Apple Reminders").tag("reminders")
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .help("Reminders go into your default list, due today. Needs Reminders allowed for Life Dashboard.")
                }
                Toggle("Include Apple Reminders", isOn: $reminders)
                    .help("Needs Reminders allowed for Life Dashboard (on the Reminders screen); the page never asks for it.")
                Toggle("Include tasks from the Tasks screen", isOn: $tasks)
            }
            Text("For browsers you've paired for the Mac's screen. It goes through the same sealed pairing as the screen; nothing new goes online, and Tap In's lock works exactly as before.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: reminders) { _, _ in WelcomeDue.onBrowser.refresh() }
        .onChange(of: tasks) { _, _ in WelcomeDue.onBrowser.refresh() }
    }
}

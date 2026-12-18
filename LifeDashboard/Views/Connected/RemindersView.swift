import SwiftUI
import EventKit

// MARK: - Model

/// One of your lists in Apple Reminders.
struct ReminderListInfo: Identifiable, Hashable {
    var id: String
    var title: String
    var color: Color
    var account: String
    var canEdit: Bool
}

/// One reminder, copied out of EventKit so the screens never hold the live object.
struct ReminderItem: Identifiable, Hashable {
    var id: String
    var title: String
    var notes: String
    var due: Date?
    var hasTime: Bool
    var priority: Int
    var isCompleted: Bool
    var completedAt: Date?
    var listID: String
    var listName: String
    var color: Color
    var created: Date?

    /// Past its day (or past its time, when it has one) and not done.
    var isOverdue: Bool {
        guard let due, !isCompleted else { return false }
        return hasTime ? due < Date() : Day.start(due) < Day.start(Date())
    }

    var isDueToday: Bool {
        guard let due else { return false }
        return Day.isSameDay(due, Date())
    }

    /// "!!!" for high, "!!" for medium and "!" for low, the way Reminders shows them.
    var priorityMarks: String {
        switch priority {
        case 1...4: return "!!!"
        case 5: return "!!"
        case 6...9: return "!"
        default: return ""
        }
    }

    /// "Today, 6:00 pm", "Tomorrow", "Wednesday", "6 Oct".
    var dueText: String {
        guard let due else { return "" }
        let day = Day.relativeLabel(due)
        return hasTime ? "\(day), \(due.formatted(date: .omitted, time: .shortened))" : day
    }
}

/// Reminders' own four levels. EventKit stores them as 0 (none), 1 (high), 5 (medium) and 9 (low).
enum ReminderPriority: Int, CaseIterable, Identifiable {
    case none = 0
    case low = 9
    case medium = 5
    case high = 1

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .none: return "None"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }

    static func from(_ value: Int) -> ReminderPriority {
        switch value {
        case 1...4: return .high
        case 5: return .medium
        case 6...9: return .low
        default: return .none
        }
    }
}

/// What the right-hand side is showing: one of the smart lists at the top, or one of your lists.
enum ReminderScope: Hashable {
    case today, scheduled, all, completed
    case list(String)
}

/// Quick dates for the one-line add box.
enum QuickDue: String, CaseIterable, Identifiable {
    case none, today, tonight, tomorrow, nextWeek

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "No date"
        case .today: return "Today"
        case .tonight: return "Tonight"
        case .tomorrow: return "Tomorrow"
        case .nextWeek: return "Next week"
        }
    }

    var symbol: String {
        switch self {
        case .none: return "calendar.badge.minus"
        case .today: return "calendar"
        case .tonight: return "moon.fill"
        case .tomorrow: return "sunrise.fill"
        case .nextWeek: return "calendar.badge.clock"
        }
    }

    /// The day (and time, for Tonight) this choice means right now.
    func resolve(now: Date = Date()) -> (date: Date?, hasTime: Bool) {
        let today = Day.start(now)
        switch self {
        case .none:
            return (nil, false)
        case .today:
            return (today, false)
        case .tonight:
            // 6 pm, or the next whole hour if it's already later than that.
            let six = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now
            if six > now { return (six, true) }
            let nextHour = Calendar.current.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
            return (nextHour, true)
        case .tomorrow:
            return (Day.adding(1, to: today), false)
        case .nextWeek:
            return (Day.adding(7, to: today), false)
        }
    }
}

// MARK: - Store

/// All your Apple Reminders lists, read and written through EventKit (the same permission the
/// Today screen uses for reminders due today). Nothing is read until access is allowed, and
/// changes sync to your iPhone through iCloud the way Reminders always does.
@MainActor
final class RemindersStore: ObservableObject {
    static let shared = RemindersStore()

    @Published private(set) var access: CalendarService.Access = .notAsked
    @Published private(set) var lists: [ReminderListInfo] = []
    /// Every reminder that isn't done yet, across all lists.
    @Published private(set) var pending: [ReminderItem] = []
    /// Reminders ticked off in the last two weeks, newest first.
    @Published private(set) var done: [ReminderItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var problem: String? = nil
    /// The reminder you last ticked off, so it can be put back for a few seconds.
    @Published private(set) var lastTicked: ReminderItem? = nil
    /// Set by ⌘K "New reminder" so the screen puts the cursor in the add box.
    @Published var wantsQuickAdd = false
    @Published var scope: ReminderScope = .today

    /// Show ticked-off reminders under each list.
    @Published var showCompleted: Bool {
        didSet { UserDefaults.standard.set(showCompleted, forKey: "reminders.showCompleted") }
    }

    /// Lets Joey list, add and tick off reminders when you ask \(JoeyWords.him). On by default; switch it off
    /// on the Reminders screen.
    @Published var joeyMayUse: Bool {
        didSet { UserDefaults.standard.set(joeyMayUse, forKey: "reminders.joey") }
    }

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?
    private var undoTimer: Task<Void, Never>?
    private var loadCount = 0

    private init() {
        showCompleted = UserDefaults.standard.bool(forKey: "reminders.showCompleted")
        joeyMayUse = UserDefaults.standard.object(forKey: "reminders.joey") as? Bool ?? true
        // Reminders changed in the Reminders app or on the iPhone: read them again.
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in RemindersStore.shared.refresh() }
        }
        updateAccess()
        if access == .granted { refresh() }
    }

    // MARK: Access

    private func updateAccess() {
        let value: CalendarService.Access
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: value = .granted
        case .notDetermined: value = .notAsked
        default: value = .denied
        }
        if access != value { access = value }
    }

    func requestAccess() async {
        do {
            _ = try await store.requestFullAccessToReminders()
        } catch {
            problem = "Couldn't ask for Reminders access. \(error.localizedDescription)"
        }
        updateAccess()
        // The Today screen's reminders use the same permission.
        CalendarService.shared.refresh()
        await load()
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
            NSWorkspace.shared.open(url)
        }
    }

    func openApp() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Reminders.app"))
    }

    /// From ⌘K: show the screen with the cursor in the add box.
    func askForQuickAdd() {
        if case .completed = scope { scope = .today }
        Router.shared.pane = .reminders
        wantsQuickAdd = true
    }

    // MARK: Reading

    func refresh() {
        Task { await load() }
    }

    /// Reads every list, every open reminder and the last two weeks of done ones.
    func load() async {
        updateAccess()
        guard access == .granted else {
            if !lists.isEmpty { lists = [] }
            if !pending.isEmpty { pending = [] }
            if !done.isEmpty { done = [] }
            return
        }
        loadCount += 1
        let thisLoad = loadCount
        isLoading = true

        let calendars = store.calendars(for: .reminder)
        let found: [ReminderListInfo] = calendars.map { list in
            let color: NSColor = list.color ?? NSColor.systemBlue
            return ReminderListInfo(id: list.calendarIdentifier, title: list.title, color: Color(nsColor: color),
                                    account: list.source?.title ?? "", canEdit: list.allowsContentModifications)
        }
        .sorted { a, b in
            if a.account != b.account { return a.account.localizedCaseInsensitiveCompare(b.account) == .orderedAscending }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }

        let openPredicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let since = Day.adding(-14, to: Day.start(Date()))
        let donePredicate = store.predicateForCompletedReminders(withCompletionDateStarting: since, ending: nil, calendars: nil)
        let openItems = await RemindersStore.fetch(store, openPredicate)
        let doneItems = await RemindersStore.fetch(store, donePredicate)

        // A newer read started while this one was waiting; let that one win.
        guard thisLoad == loadCount else { return }
        if lists != found { lists = found }
        let sortedOpen = openItems.sorted(by: RemindersStore.order)
        if pending != sortedOpen { pending = sortedOpen }
        let sortedDone = doneItems.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        if done != sortedDone { done = sortedDone }
        // The list you were looking at was deleted somewhere else.
        if case .list(let id) = scope, !found.contains(where: { $0.id == id }) { scope = .today }
        isLoading = false
    }

    nonisolated private static func fetch(_ store: EKEventStore, _ predicate: NSPredicate) async -> [ReminderItem] {
        await withCheckedContinuation { continuation in
            _ = store.fetchReminders(matching: predicate) { found in
                let list: [EKReminder] = found ?? []
                let items: [ReminderItem] = list.map { RemindersStore.copy($0) }
                continuation.resume(returning: items)
            }
        }
    }

    nonisolated private static func copy(_ reminder: EKReminder) -> ReminderItem {
        var due: Date? = nil
        var hasTime = false
        if let components = reminder.dueDateComponents {
            due = Calendar.current.date(from: components)
            hasTime = components.hour != nil
        }
        let color: NSColor = reminder.calendar?.color ?? NSColor.systemGray
        return ReminderItem(
            id: reminder.calendarItemIdentifier,
            title: reminder.title ?? "Untitled",
            notes: reminder.notes ?? "",
            due: due,
            hasTime: hasTime,
            priority: reminder.priority,
            isCompleted: reminder.isCompleted,
            completedAt: reminder.completionDate,
            listID: reminder.calendar?.calendarIdentifier ?? "",
            listName: reminder.calendar?.title ?? "",
            color: Color(nsColor: color),
            created: reminder.creationDate
        )
    }

    /// Dated reminders first, soonest first; then the rest, oldest first, like Reminders.
    nonisolated private static func order(_ a: ReminderItem, _ b: ReminderItem) -> Bool {
        switch (a.due, b.due) {
        case let (x?, y?):
            return x < y
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        default:
            return (a.created ?? .distantPast) < (b.created ?? .distantPast)
        }
    }

    func items(in scope: ReminderScope) -> [ReminderItem] {
        switch scope {
        case .today: return pending.filter { $0.isOverdue || $0.isDueToday }
        case .scheduled: return pending.filter { $0.due != nil }
        case .all: return pending
        case .completed: return done
        case .list(let id): return pending.filter { $0.listID == id }
        }
    }

    func doneItems(inList id: String) -> [ReminderItem] {
        done.filter { $0.listID == id }
    }

    func list(_ id: String) -> ReminderListInfo? {
        lists.first { $0.id == id }
    }

    /// The list new reminders go into unless you pick another.
    var defaultListID: String? {
        store.defaultCalendarForNewReminders()?.calendarIdentifier ?? lists.first(where: { $0.canEdit })?.id
    }

    var dueCount: Int { items(in: .today).count }

    /// For the Home tile.
    var homeDetail: String {
        guard access == .granted else { return "Your lists from Reminders" }
        if pending.isEmpty { return lists.isEmpty ? "Your lists from Reminders" : "All done" }
        let due = dueCount
        return due == 0 ? "\(pending.count) open" : "\(due) due today"
    }

    // MARK: Changing

    private func reminder(_ id: String) -> EKReminder? {
        store.calendarItem(withIdentifier: id) as? EKReminder
    }

    private func calendar(for id: String?) -> EKCalendar? {
        if let id, let found = store.calendar(withIdentifier: id), found.allowsContentModifications { return found }
        return store.defaultCalendarForNewReminders()
    }

    private func save(_ reminder: EKReminder) -> Bool {
        do {
            try store.save(reminder, commit: true)
            problem = nil
            return true
        } catch {
            problem = "Couldn't save to Reminders. \(error.localizedDescription)"
            return false
        }
    }

    /// Sets the day (and time) a reminder is due. A time also gets an alert, the way Reminders
    /// does it, so your iPhone and Mac remind you. Alerts by place, or ones you set in Reminders
    /// without a date, are left alone.
    private func apply(due: Date?, hasTime: Bool, to reminder: EKReminder) {
        for alarm in reminder.alarms ?? [] where alarm.absoluteDate != nil {
            reminder.removeAlarm(alarm)
        }
        guard let due else {
            reminder.dueDateComponents = nil
            return
        }
        let parts: Set<Calendar.Component> = hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
        reminder.dueDateComponents = Calendar.current.dateComponents(parts, from: due)
        if hasTime {
            reminder.addAlarm(EKAlarm(absoluteDate: due))
        }
    }

    /// Adds a reminder. With no list it goes into your default Reminders list.
    @discardableResult
    func add(title: String, listID: String?, due: Date?, hasTime: Bool, priority: Int = 0, notes: String = "") -> Bool {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, access == .granted else { return false }
        guard let list = calendar(for: listID) else {
            problem = "There's no list to add to. Make one with New list first."
            return false
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = clean
        let cleanNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanNotes.isEmpty { reminder.notes = cleanNotes }
        reminder.priority = priority
        reminder.calendar = list
        apply(due: due, hasTime: hasTime, to: reminder)
        guard save(reminder) else { return false }
        refresh()
        CalendarService.shared.refresh()
        return true
    }

    /// Saves changes from the edit sheet.
    @discardableResult
    func update(_ item: ReminderItem, title: String, listID: String, due: Date?, hasTime: Bool, priority: Int, notes: String) -> Bool {
        guard let reminder = reminder(item.id) else {
            problem = "That reminder isn't there any more. It may have been deleted on another device."
            refresh()
            return false
        }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { reminder.title = clean }
        let cleanNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        reminder.notes = cleanNotes.isEmpty ? nil : cleanNotes
        reminder.priority = priority
        if listID != item.listID, let list = calendar(for: listID) { reminder.calendar = list }
        if due != item.due || hasTime != item.hasTime {
            apply(due: due, hasTime: hasTime, to: reminder)
        }
        guard save(reminder) else { return false }
        refresh()
        CalendarService.shared.refresh()
        return true
    }

    func setDue(_ item: ReminderItem, _ day: Date?) {
        update(item, title: item.title, listID: item.listID, due: day, hasTime: false, priority: item.priority, notes: item.notes)
    }

    func move(_ item: ReminderItem, to listID: String) {
        update(item, title: item.title, listID: listID, due: item.due, hasTime: item.hasTime, priority: item.priority, notes: item.notes)
    }

    /// Ticks a reminder off (or back on). It moves straight away; Undo puts it back.
    func setDone(_ item: ReminderItem, _ isDone: Bool) {
        guard let reminder = reminder(item.id) else {
            refresh()
            return
        }
        reminder.isCompleted = isDone
        guard save(reminder) else { return }
        var changed = item
        changed.isCompleted = isDone
        changed.completedAt = isDone ? Date() : nil
        withAnimation(.easeOut(duration: 0.2)) {
            pending.removeAll { $0.id == item.id }
            done.removeAll { $0.id == item.id }
            if isDone {
                done.insert(changed, at: 0)
            } else {
                pending.append(changed)
                pending.sort(by: RemindersStore.order)
            }
        }
        undoTimer?.cancel()
        if isDone {
            lastTicked = changed
            undoTimer = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if !Task.isCancelled { RemindersStore.shared.lastTicked = nil }
            }
        } else {
            lastTicked = nil
        }
        CalendarService.shared.refresh()
    }

    func undoLastTick() {
        guard let item = lastTicked else { return }
        setDone(item, false)
    }

    /// Makes a new list in the same account as your default list (usually iCloud).
    @discardableResult
    func makeList(named name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, access == .granted else { return false }
        let source = store.defaultCalendarForNewReminders()?.source
            ?? store.sources.first(where: { $0.sourceType == .calDAV })
            ?? store.sources.first(where: { $0.sourceType == .local })
        guard let source else {
            problem = "Couldn't find an account to make the list in. Make it in Reminders instead."
            return false
        }
        let list = EKCalendar(for: .reminder, eventStore: store)
        list.title = clean
        list.source = source
        do {
            try store.saveCalendar(list, commit: true)
            problem = nil
            scope = .list(list.calendarIdentifier)
            refresh()
            return true
        } catch {
            problem = "Couldn't make the list. \(error.localizedDescription)"
            return false
        }
    }

    // MARK: Joey

    /// Joey's `reminders` tool: list, add or tick off.
    func runForJoey(action: String, filter: String, list: String, title: String, dueInDays: Int?, time: String) async -> String {
        guard joeyMayUse else {
            return "The user hasn't let Joey use Reminders. They can allow it at the bottom of the Reminders screen."
        }
        updateAccess()
        guard access == .granted else {
            return "Reminders isn't connected in Life Dashboard yet. The user can connect it on the Reminders screen."
        }
        await load()

        let wanted = list.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var named: ReminderListInfo? = nil
        if !wanted.isEmpty {
            named = lists.first { $0.title.lowercased() == wanted } ?? lists.first { $0.title.lowercased().contains(wanted) }
            if named == nil {
                return "There's no list called \(list). The lists are: \(lists.map { $0.title }.joined(separator: ", "))."
            }
        }

        switch action {
        case "add":
            guard !title.isEmpty else { return "Nothing to add." }
            var due: Date? = nil
            var hasTime = false
            if let days = dueInDays { due = Day.adding(max(0, days), to: Day.start(Date())) }
            let parts = time.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]) {
                let day = due ?? Day.start(Date())
                due = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day)
                hasTime = due != nil
            }
            let target = named?.id ?? defaultListID
            guard add(title: title, listID: target, due: due, hasTime: hasTime) else {
                return problem ?? "Couldn't add it."
            }
            let where_ = target.flatMap { self.list($0)?.title } ?? "Reminders"
            var said = "Added \u{201C}\(title)\u{201D} to \(where_)"
            if let due {
                let day = Day.relativePhrase(due)
                said += hasTime ? ", \(day) at \(due.formatted(date: .omitted, time: .shortened)) with an alert" : ", due \(day)"
            }
            return said + "."

        case "complete":
            let needle = title.lowercased()
            guard !needle.isEmpty else { return "Which reminder?" }
            let pool = named.map { items(in: .list($0.id)) } ?? pending
            guard let item = pool.first(where: { $0.title.lowercased() == needle })
                    ?? pool.first(where: { $0.title.lowercased().contains(needle) }) else {
                return "No open reminder matches \(title)."
            }
            setDone(item, true)
            return "Ticked off \u{201C}\(item.title)\u{201D} in \(item.listName)."

        default:
            let picked: [ReminderItem]
            if let named {
                picked = items(in: .list(named.id))
            } else {
                switch filter {
                case "all": picked = pending
                case "scheduled": picked = items(in: .scheduled)
                default: picked = items(in: .today)
                }
            }
            if picked.isEmpty { return "Nothing open there." }
            let lines = picked.prefix(40).map { item -> String in
                var line = "- \(item.title) [\(item.listName)]"
                if item.due != nil { line += " due \(item.dueText)" }
                if item.isOverdue { line += " (overdue)" }
                if !item.priorityMarks.isEmpty { line += " priority \(ReminderPriority.from(item.priority).title.lowercased())" }
                return line
            }
            let more = picked.count > 40 ? "\n…and \(picked.count - 40) more." : ""
            return lines.joined(separator: "\n") + more
        }
    }
}

// MARK: - Reminders screen

struct RemindersView: View {
    @ObservedObject private var service = RemindersStore.shared
    @State private var search = ""
    @State private var newTitle = ""
    @State private var newDue: QuickDue = .today
    @State private var targetListID: String? = nil
    @State private var editing: ReminderItem? = nil
    @State private var addingFull = false
    @State private var makingList = false
    @FocusState private var addFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Reminders", subtitle: subtitle) {
                    if service.access == .granted {
                        TextField("Search reminders", text: $search)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 220)
                        Button {
                            service.refresh()
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .disabled(service.isLoading)
                        Button {
                            makingList = true
                        } label: {
                            Label("New list", systemImage: "list.bullet.rectangle")
                        }
                    }
                    Button("Open Reminders") { service.openApp() }
                    if service.access == .granted {
                        Button {
                            addingFull = true
                        } label: {
                            Label("New reminder", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                if let problem = service.problem {
                    Surface {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.warn)
                    }
                }

                switch service.access {
                case .notAsked:
                    connectCard
                case .denied:
                    deniedCard
                case .granted:
                    HStack(alignment: .top, spacing: Theme.gap) {
                        listsPanel
                            .frame(width: 290)
                        remindersPanel
                    }
                    Toggle("Let Joey see, add and tick off reminders when you ask \(JoeyWords.him)", isOn: $service.joeyMayUse)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Text("Tip: ⌘K, then \"New reminder\", from anywhere. Double-click a reminder to edit it, or right-click for quick dates and moving it to another list. Everything syncs to your iPhone through iCloud.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .overlay(alignment: .bottom) {
            undoToast
        }
        .animation(.easeOut(duration: 0.2), value: service.lastTicked?.id)
        .task {
            newDue = defaultDue(for: service.scope)
            await service.load()
            if service.wantsQuickAdd { focusAddBox() }
        }
        .onChange(of: service.wantsQuickAdd) { _, wants in
            if wants { focusAddBox() }
        }
        .onChange(of: service.scope) { _, scope in
            newDue = defaultDue(for: scope)
        }
        .sheet(item: $editing) { item in
            ReminderEditor(item: item, startListID: item.listID)
        }
        .sheet(isPresented: $addingFull) {
            ReminderEditor(item: nil, startListID: addTarget)
        }
        .sheet(isPresented: $makingList) {
            NewReminderListSheet()
        }
    }

    private var subtitle: String {
        switch service.access {
        case .notAsked: return "All your lists from Apple Reminders, right here."
        case .denied: return "Reminders access is off."
        case .granted:
            if service.isLoading && service.pending.isEmpty { return "Reading your reminders…" }
            let due = service.dueCount
            let pending = service.pending.count
            if pending == 0 { return "Nothing left to do." }
            return due == 0 ? "\(pending) open" : "\(pending) open, \(due) due today"
        }
    }

    // MARK: Not connected

    private var connectCard: some View {
        Surface(padding: 22) {
            HStack(alignment: .top, spacing: 16) {
                SymbolBadge(symbol: "checklist", color: Theme.seriesA, size: 46)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connect Reminders")
                        .font(.headline)
                    Text("See every list from the Reminders app, add reminders in one line, tick them off, and change dates, priority and lists. Changes sync to your iPhone through iCloud, the same as in Reminders. If the Today screen already shows your reminders, this is the same permission.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Connect Reminders") {
                        Task { await service.requestAccess() }
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                }
            }
        }
    }

    private var deniedCard: some View {
        Surface(padding: 22) {
            HStack(alignment: .top, spacing: 16) {
                SymbolBadge(symbol: "lock.fill", color: Theme.warn, size: 46)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Reminders access is off")
                        .font(.headline)
                    Text("Allow full access for Life Dashboard in System Settings, under Privacy & Security, Reminders. Then come back here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Open System Settings") { service.openPrivacySettings() }
                            .buttonStyle(.borderedProminent)
                        Button("Check again") { service.refresh() }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    // MARK: Lists

    private var listsPanel: some View {
        Panel("Lists") {
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    smartTile(.today, title: "Today", symbol: "calendar.circle.fill", color: Theme.seriesA)
                    smartTile(.scheduled, title: "Scheduled", symbol: "calendar.badge.clock", color: Theme.warn)
                    smartTile(.all, title: "All", symbol: "tray.circle.fill", color: Color.gray)
                    smartTile(.completed, title: "Completed", symbol: "checkmark.circle.fill", color: Theme.good)
                }

                if service.lists.isEmpty {
                    EmptyHint(symbol: "list.bullet", title: service.isLoading ? "Reading lists…" : "No lists yet",
                              message: "Make one with New list, or in the Reminders app.")
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(accounts, id: \.self) { account in
                            if accounts.count > 1 {
                                Text(account.isEmpty ? "On this Mac" : account)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 8)
                                    .padding(.bottom, 2)
                            }
                            ForEach(service.lists.filter { $0.account == account }) { list in
                                listRow(list)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Account names in the order the lists are sorted.
    private var accounts: [String] {
        var seen: [String] = []
        for list in service.lists where !seen.contains(list.account) {
            seen.append(list.account)
        }
        return seen
    }

    private func smartTile(_ scope: ReminderScope, title: String, symbol: String, color: Color) -> some View {
        let isSelected = service.scope == scope && search.isEmpty
        let count = service.items(in: scope).count
        return Button {
            search = ""
            service.scope = scope
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    Image(systemName: symbol)
                        .font(.system(size: 22))
                        .foregroundStyle(isSelected ? Color.white : color)
                    Spacer(minLength: 4)
                    Text("\(count)")
                        .font(.stat(20))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                }
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.9) : .secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? color : Color.primary.opacity(0.05))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(count)")
    }

    private func listRow(_ list: ReminderListInfo) -> some View {
        let isSelected = service.scope == .list(list.id) && search.isEmpty
        let count = service.items(in: .list(list.id)).count
        return Button {
            search = ""
            service.scope = .list(list.id)
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(list.color)
                    .frame(width: 24, height: 24)
                    .overlay(
                        Image(systemName: "list.bullet")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.white)
                    )
                Text(list.title)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : .secondary)
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isSelected ? Theme.accent : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Reminders

    private var scopeTitle: String {
        if !search.isEmpty { return "Matches" }
        switch service.scope {
        case .today: return "Today"
        case .scheduled: return "Scheduled"
        case .all: return "All"
        case .completed: return "Completed"
        case .list(let id): return service.list(id)?.title ?? "List"
        }
    }

    private var isListScope: Bool {
        if case .list = service.scope { return true }
        return false
    }

    private var rows: [ReminderItem] {
        let words = search.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return service.items(in: service.scope) }
        return (service.pending + service.done).filter { item in
            let text = (item.title + " " + item.notes + " " + item.listName).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    private var remindersPanel: some View {
        Panel(scopeTitle) {
            if isListScope && search.isEmpty {
                Toggle("Show done", isOn: $service.showCompleted)
                    .toggleStyle(.checkbox)
                    .font(.callout)
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                if service.scope != .completed || !search.isEmpty {
                    addRow
                    Divider()
                }
                if service.isLoading && service.pending.isEmpty && service.done.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(30)
                } else if rows.isEmpty {
                    EmptyHint(symbol: emptySymbol, title: emptyTitle, message: emptyMessage)
                } else if service.scope == .scheduled && search.isEmpty {
                    ForEach(dayGroups) { group in
                        Text(group.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(group.isOverdue ? Theme.warn : .secondary)
                            .padding(.top, 6)
                        rowList(group.items, showList: true)
                    }
                } else {
                    rowList(rows, showList: !isListScope || !search.isEmpty)
                }

                if case .list(let id) = service.scope, search.isEmpty, service.showCompleted {
                    let finished = service.doneItems(inList: id)
                    if !finished.isEmpty {
                        Text("Done in the last two weeks")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                        rowList(finished, showList: false)
                    }
                }
            }
        }
    }

    private func rowList(_ items: [ReminderItem], showList: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                ReminderRow(item: item, showList: showList) {
                    service.setDone(item, !item.isCompleted)
                } edit: {
                    editing = item
                }
                .contextMenu { menu(for: item) }
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func menu(for item: ReminderItem) -> some View {
        Button("Edit…") { editing = item }
        Button(item.isCompleted ? "Mark as not done" : "Mark as done") {
            service.setDone(item, !item.isCompleted)
        }
        if !item.isCompleted {
            Divider()
            Button("Due today") { service.setDue(item, Day.start(Date())) }
            Button("Due tomorrow") { service.setDue(item, Day.adding(1, to: Day.start(Date()))) }
            Button("Due next week") { service.setDue(item, Day.adding(7, to: Day.start(Date()))) }
            if item.due != nil {
                Button("Remove the date") { service.setDue(item, nil) }
            }
            Menu("Move to") {
                ForEach(service.lists.filter { $0.canEdit && $0.id != item.listID }) { list in
                    Button(list.title) { service.move(item, to: list.id) }
                }
            }
        }
        Divider()
        Button("Open Reminders") { service.openApp() }
    }

    private struct DayGroup: Identifiable {
        var id: Date
        var title: String
        var isOverdue: Bool
        var items: [ReminderItem]
    }

    /// Scheduled reminders by day, with everything overdue together at the top.
    private var dayGroups: [DayGroup] {
        let today = Day.start(Date())
        var overdue: [ReminderItem] = []
        var byDay: [Date: [ReminderItem]] = [:]
        for item in rows {
            guard let due = item.due else { continue }
            if item.isOverdue {
                overdue.append(item)
            } else {
                byDay[Day.start(due), default: []].append(item)
            }
        }
        var groups: [DayGroup] = []
        if !overdue.isEmpty {
            groups.append(DayGroup(id: .distantPast, title: "Overdue", isOverdue: true, items: overdue))
        }
        for day in byDay.keys.sorted() {
            let label = day == today ? "Today" : Day.relativeLabel(day)
            let full = day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            let title = label == full ? label : "\(label) · \(full)"
            groups.append(DayGroup(id: day, title: title, isOverdue: false, items: byDay[day] ?? []))
        }
        return groups
    }

    private var emptySymbol: String {
        if !search.isEmpty { return "magnifyingglass" }
        switch service.scope {
        case .completed: return "checkmark.circle"
        case .scheduled: return "calendar"
        default: return "checklist.checked"
        }
    }

    private var emptyTitle: String {
        if !search.isEmpty { return "Nothing matches" }
        switch service.scope {
        case .today: return "Nothing due today"
        case .scheduled: return "Nothing scheduled"
        case .completed: return "Nothing ticked off lately"
        default: return "All done"
        }
    }

    private var emptyMessage: String {
        if !search.isEmpty { return "Try another word." }
        switch service.scope {
        case .completed: return "Reminders you tick off show here for two weeks."
        default: return "Type above and press Return to add one."
        }
    }

    // MARK: Adding

    private var addTarget: String? {
        if case .list(let id) = service.scope { return id }
        return targetListID ?? service.defaultListID
    }

    private var addColor: Color {
        guard let id = addTarget, let list = service.list(id) else { return Theme.accent }
        return list.color
    }

    private var addRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 19))
                .foregroundStyle(addColor)
            TextField("Add a reminder and press Return", text: $newTitle)
                .textFieldStyle(.plain)
                .font(.body)
                .focused($addFocused)
                .onSubmit(addQuick)
            Menu {
                ForEach(QuickDue.allCases) { choice in
                    Button {
                        newDue = choice
                    } label: {
                        Label(choice.title, systemImage: choice.symbol)
                    }
                }
            } label: {
                Label(newDue.title, systemImage: newDue.symbol)
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .help("When it's due. Tonight also sets an alert.")
            if !isListScope && service.lists.filter({ $0.canEdit }).count > 1 {
                Picker("List", selection: listChoice) {
                    ForEach(service.lists.filter { $0.canEdit }) { list in
                        Text(list.title).tag(list.id)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help("Which list it goes in")
            }
            Button("Add", action: addQuick)
                .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(addFocused ? 0.06 : 0.035))
        )
    }

    /// The list picker's choice, falling back to your default list.
    private var listChoice: Binding<String> {
        Binding(
            get: { targetListID ?? service.defaultListID ?? "" },
            set: { targetListID = $0 }
        )
    }

    private func addQuick() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let when = newDue.resolve()
        if service.add(title: title, listID: addTarget, due: when.date, hasTime: when.hasTime) {
            newTitle = ""
            addFocused = true
        }
    }

    private func defaultDue(for scope: ReminderScope) -> QuickDue {
        switch scope {
        case .today, .scheduled: return .today
        default: return .none
        }
    }

    private func focusAddBox() {
        service.wantsQuickAdd = false
        if case .completed = service.scope { service.scope = .today }
        search = ""
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            addFocused = true
        }
    }

    // MARK: Undo

    @ViewBuilder
    private var undoToast: some View {
        if let ticked = service.lastTicked {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.good)
                Text("Done: \(ticked.title)")
                    .lineLimit(1)
                Button("Undo") { service.undoLastTick() }
                    .buttonStyle(.link)
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Capsule().fill(.regularMaterial))
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .padding(.bottom, 22)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - Row

private struct ReminderRow: View {
    let item: ReminderItem
    let showList: Bool
    let toggle: () -> Void
    let edit: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            CheckCircle(isOn: item.isCompleted, color: item.color, size: 20, action: toggle)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if !item.priorityMarks.isEmpty && !item.isCompleted {
                        Text(item.priorityMarks)
                            .font(.body.weight(.bold))
                            .foregroundStyle(item.color)
                    }
                    Text(item.title)
                        .strikethrough(item.isCompleted)
                        .foregroundStyle(item.isCompleted ? Color.secondary : Color.primary)
                        .lineLimit(3)
                }
                if !item.notes.isEmpty {
                    Text(item.notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if hasDetails {
                    HStack(spacing: 10) {
                        if item.isCompleted, let finished = item.completedAt {
                            Label("Done \(Day.relativePhrase(finished))", systemImage: "checkmark")
                                .foregroundStyle(.secondary)
                        } else if item.due != nil {
                            Label(item.dueText, systemImage: item.hasTime ? "clock" : "calendar")
                                .foregroundStyle(item.isOverdue ? Theme.warn : Color.secondary)
                        }
                        if showList {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(item.color)
                                    .frame(width: 7, height: 7)
                                Text(item.listName)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .font(.caption)
                }
            }
            Spacer(minLength: 6)
            Button(action: edit) {
                Image(systemName: "info.circle")
                    .font(.system(size: 15))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .opacity(hovering ? 1 : 0)
            .help("Edit this reminder")
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.05 : 0))
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: edit)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) { hovering = inside }
        }
    }

    private var hasDetails: Bool {
        (item.isCompleted && item.completedAt != nil) || item.due != nil || showList
    }
}

// MARK: - Edit sheet

/// Adds a new reminder (item nil) or edits one: title, notes, date and time, priority and list.
private struct ReminderEditor: View {
    let item: ReminderItem?
    let startListID: String?
    @ObservedObject private var service = RemindersStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var notes = ""
    @State private var hasDate = false
    @State private var hasTime = false
    @State private var date = Date()
    @State private var priority: ReminderPriority = .none
    @State private var listID = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(item == nil ? "New reminder" : "Edit reminder")
                .font(.display(22))
            TextField("Title", text: $title)
                .textFieldStyle(.roundedBorder)
            TextField("Notes", text: $notes, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text("Date").foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Toggle("On a day", isOn: $hasDate.animation(.easeOut(duration: 0.15)))
                            .toggleStyle(.checkbox)
                        if hasDate {
                            DatePicker("Date", selection: $date, displayedComponents: dateParts)
                                .labelsHidden()
                            Toggle("At a time", isOn: $hasTime)
                                .toggleStyle(.checkbox)
                        }
                    }
                }
                GridRow {
                    Text("Priority").foregroundStyle(.secondary)
                    Picker("Priority", selection: $priority) {
                        ForEach(ReminderPriority.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 260)
                }
                GridRow {
                    Text("List").foregroundStyle(.secondary)
                    Picker("List", selection: $listID) {
                        ForEach(service.lists.filter { $0.canEdit }) { list in
                            Label {
                                Text(list.title)
                            } icon: {
                                Image(systemName: "circle.fill").foregroundStyle(list.color)
                            }
                            .tag(list.id)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            if hasDate && hasTime {
                Text("You'll get an alert at that time on your Mac and iPhone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                if item != nil {
                    Button("Open Reminders") { service.openApp() }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(item == nil ? "Add" : "Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 500)
        .onAppear(perform: load)
    }

    private var dateParts: DatePickerComponents {
        hasTime ? [.date, .hourAndMinute] : [.date]
    }

    private func load() {
        listID = startListID ?? service.defaultListID ?? ""
        guard let item else {
            hasDate = false
            date = nextHour()
            return
        }
        title = item.title
        notes = item.notes
        priority = ReminderPriority.from(item.priority)
        hasDate = item.due != nil
        hasTime = item.hasTime
        date = item.due ?? nextHour()
    }

    private func nextHour() -> Date {
        Calendar.current.nextDate(after: Date(), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? Date()
    }

    private func save() {
        let due: Date? = hasDate ? (hasTime ? date : Day.start(date)) : nil
        let ok: Bool
        if let item {
            // Only touch the date if it was actually changed, so alerts set elsewhere stay.
            let sameDate = (item.due != nil) == hasDate && item.hasTime == hasTime && (!hasDate || item.due == due)
            ok = service.update(item, title: title, listID: listID,
                                due: sameDate ? item.due : due, hasTime: sameDate ? item.hasTime : hasTime,
                                priority: priority.rawValue, notes: notes)
        } else {
            ok = service.add(title: title, listID: listID.isEmpty ? nil : listID, due: due, hasTime: hasTime && hasDate,
                             priority: priority.rawValue, notes: notes)
        }
        if ok { dismiss() }
    }
}

// MARK: - New list sheet

private struct NewReminderListSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New list")
                .font(.display(22))
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            HStack {
                Text("Made in the same account as your default list, so it shows on your iPhone too.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Make list", action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 440)
    }

    private func save() {
        if RemindersStore.shared.makeList(named: name) { dismiss() }
    }
}

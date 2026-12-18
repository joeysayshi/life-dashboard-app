import SwiftUI
import UIKit

/// The iPhone's own copy of Life Dashboard's data, from the Life Dashboard account, so tasks,
/// habits, the journal and check-in work with the Mac off or out of reach. Taps change this copy
/// straight away (and the screen with it), then it syncs: fetch the account's copy, join it item by
/// item with this one (SyncMerge, the same as the Mac), take in what changed and save back what's
/// new. The Mac does the same every minute, so a task added here shows up there.
///
/// The copy is the Mac's whole synced data as plain JSON (tasks, habits and days are written in
/// exactly the Mac's shape); only those parts and Joey's memory are changed here. Kept in this
/// app's own files with iOS file protection; nothing goes anywhere but the account.
@MainActor
final class PhoneStore: ObservableObject {
    static let shared = PhoneStore()

    /// Bumped on every change, so screens redraw.
    @Published private(set) var version = 0
    @Published private(set) var syncing = false
    @Published private(set) var lastSynced: Date? = UserDefaults.standard.object(forKey: "phoneSync.last") as? Date
    @Published private(set) var problem: String?
    /// True once there's a copy from the account (or the account had none).
    @Published private(set) var hasCopy: Bool

    private var data: [String: Any]
    private var pending: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var again = false

    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Account", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    private static var dataURL: URL { folder.appendingPathComponent("data.json") }
    private static var baseURL: URL { folder.appendingPathComponent("base.json") }

    private init() {
        if let raw = try? Data(contentsOf: Self.dataURL),
           let saved = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] {
            data = saved
            hasCopy = true
        } else {
            data = [:]
            hasCopy = false
        }
    }

    var isOn: Bool { PhoneAccount.shared.isSignedIn }

    // MARK: Syncing

    /// Called when the app comes to the front or goes away: sync now and every minute while open.
    func foreground(_ active: Bool) {
        ticker?.cancel()
        ticker = nil
        guard active, isOn else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sync()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    func afterSignIn() async {
        await sync()
    }

    func reset() {
        ticker?.cancel()
        pending?.cancel()
        data = [:]
        hasCopy = false
        try? FileManager.default.removeItem(at: Self.dataURL)
        try? FileManager.default.removeItem(at: Self.baseURL)
        UserDefaults.standard.removeObject(forKey: "phoneSync.last")
        lastSynced = nil
        version += 1
    }

    /// A change was made here: save it now, sync it shortly.
    private func changed() {
        version += 1
        hasCopy = true
        saveLocal()
        publishWidget()
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    func sync() async {
        guard isOn else { return }
        if syncing { again = true; return }
        syncing = true
        // Finishes even if the app is closed straight after a tap.
        let background = UIApplication.shared.beginBackgroundTask(withName: "Sync") {}
        defer {
            syncing = false
            UIApplication.shared.endBackgroundTask(background)
            if again { again = false; Task { await self.sync() } }
        }
        do {
            let remote = try await PhoneAccount.shared.call("api/sync", timeout: 45)
            let remoteData = remote["data"] as? [String: Any]
            guard let remoteData else {
                // The account has nothing yet. The Mac fills it once it syncs.
                if !data.isEmpty { try await save(data) }
                markSynced()
                return
            }
            let local = SyncMerge.normalized(data) as? [String: Any] ?? data
            let base: Any? = hasCopy ? loadBase() : remoteData
            let merged = (SyncMerge.merge(base: base, local: hasCopy ? local : remoteData, remote: remoteData) as? [String: Any]) ?? remoteData
            if !SyncMerge.same(merged, data) {
                data = merged
                hasCopy = true
                saveLocal()
                version += 1
                publishWidget()
            }
            if !SyncMerge.same(merged, remoteData) {
                try await save(merged)
            } else {
                saveBase(merged)
            }
            markSynced()
        } catch {
            problem = "Couldn't sync: \(error.localizedDescription)"
        }
    }

    private func save(_ payload: [String: Any]) async throws {
        _ = try await PhoneAccount.shared.call("api/sync", method: "POST",
                                               body: ["data": payload, "settings": payload["settings"] ?? NSNull(),
                                                      "device": UIDevice.current.name], timeout: 60)
        saveBase(payload)
    }

    private func markSynced() {
        problem = nil
        lastSynced = Date()
        UserDefaults.standard.set(lastSynced, forKey: "phoneSync.last")
    }

    private func saveLocal() {
        guard let raw = try? JSONSerialization.data(withJSONObject: data) else { return }
        try? raw.write(to: Self.dataURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func loadBase() -> Any? {
        guard let raw = try? Data(contentsOf: Self.baseURL) else { return nil }
        return try? JSONSerialization.jsonObject(with: raw)
    }

    private func saveBase(_ object: [String: Any]) {
        guard let raw = try? JSONSerialization.data(withJSONObject: object) else { return }
        try? raw.write(to: Self.baseURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: Reading

    private var settings: [String: Any] { data["settings"] as? [String: Any] ?? [:] }
    var name: String { settings["name"] as? String ?? "" }
    var persona: String { settings["persona"] as? String ?? "" }
    var waterTarget: Int { (settings["waterTarget"] as? NSNumber)?.intValue ?? 8 }
    var sleepTarget: Double { (settings["sleepTarget"] as? NSNumber)?.doubleValue ?? 8 }
    var city: String { settings["city"] as? String ?? "" }
    var macLocation: (latitude: Double, longitude: Double)? {
        guard let lat = (settings["latitude"] as? NSNumber)?.doubleValue,
              let lon = (settings["longitude"] as? NSNumber)?.doubleValue, lat != 0 || lon != 0 else { return nil }
        return (lat, lon)
    }

    struct Task_: Identifiable, Equatable {
        var id: String
        var title: String
        var notes: String
        var due: Date?
        var priority: Bool
        var created: Date
        var completed: Date?
        var done: Bool { completed != nil }
        var overdue: Bool {
            guard let due, !done else { return false }
            return Calendar.current.startOfDay(for: due) < Calendar.current.startOfDay(for: Date())
        }
    }

    struct Habit_: Identifiable, Equatable {
        var id: String
        var name: String
        var symbol: String
        var weekdays: Set<Int>
        var created: Date
        var archived: Bool
        var completions: Set<String>
    }

    var tasks: [Task_] {
        (data["tasks"] as? [[String: Any]] ?? []).compactMap { item in
            guard let id = item["id"] as? String, let title = item["title"] as? String else { return nil }
            return Task_(id: id, title: title, notes: item["notes"] as? String ?? "", due: Stamp.date(item["due"]),
                         priority: item["isPriority"] as? Bool ?? false, created: Stamp.date(item["createdAt"]) ?? Date(),
                         completed: Stamp.date(item["completedAt"]))
        }
    }

    /// The same list as the Mac's Today: done today, due by today, or starred.
    var todayTasks: [Task_] {
        let today = Calendar.current.startOfDay(for: Date())
        return tasks.filter { task in
            if let done = task.completed { return Calendar.current.isDate(done, inSameDayAs: today) }
            if let due = task.due, Calendar.current.startOfDay(for: due) <= today { return true }
            return task.priority
        }
        .sorted { a, b in
            if a.done != b.done { return !a.done }
            if a.priority != b.priority { return a.priority }
            return (a.due ?? .distantFuture) < (b.due ?? .distantFuture)
        }
    }

    var habits: [Habit_] {
        (data["habits"] as? [[String: Any]] ?? []).compactMap { item in
            guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
            return Habit_(id: id, name: name, symbol: item["symbol"] as? String ?? "checkmark.circle",
                          weekdays: Set((item["weekdays"] as? [NSNumber] ?? []).map(\.intValue)),
                          created: Stamp.date(item["createdAt"]) ?? .distantPast, archived: item["archived"] as? Bool ?? false,
                          completions: Set(item["completions"] as? [String] ?? []))
        }
    }

    /// Habits scheduled today, as on the Mac.
    var todayHabits: [Habit_] {
        let now = Date()
        let weekday = Calendar.current.component(.weekday, from: now)
        let key = Stamp.dayKey(now)
        return habits.filter { habit in
            guard !habit.archived, habit.weekdays.contains(weekday) else { return false }
            return Calendar.current.startOfDay(for: now) >= Calendar.current.startOfDay(for: habit.created) || habit.completions.contains(key)
        }
    }

    /// Consecutive scheduled days done, counting back from today (an unfinished today doesn't break it).
    func streak(_ habit: Habit_) -> Int {
        guard !habit.weekdays.isEmpty else { return 0 }
        var count = 0
        let start = Calendar.current.startOfDay(for: Date())
        for offset in 0..<3650 {
            guard let date = Calendar.current.date(byAdding: .day, value: -offset, to: start) else { break }
            guard habit.weekdays.contains(Calendar.current.component(.weekday, from: date)) else { continue }
            if habit.completions.contains(Stamp.dayKey(date)) {
                count += 1
            } else if offset > 0 {
                break
            }
        }
        return count
    }

    func day(_ date: Date = Date()) -> [String: Any] {
        (data["days"] as? [String: Any])?[Stamp.dayKey(date)] as? [String: Any] ?? [:]
    }

    struct JournalDay: Identifiable { var id: String; var date: Date; var note: String; var gratitude: String; var mood: Int? }

    /// Days with something written, newest first (the last 90).
    var journal: [JournalDay] {
        let days = data["days"] as? [String: Any] ?? [:]
        return days.compactMap { key, value -> JournalDay? in
            guard let log = value as? [String: Any], let date = Stamp.day(key) else { return nil }
            let note = log["note"] as? String ?? "", gratitude = log["gratitude"] as? String ?? ""
            guard !note.isEmpty || !gratitude.isEmpty else { return nil }
            return JournalDay(id: key, date: date, note: note, gratitude: gratitude, mood: (log["mood"] as? NSNumber)?.intValue)
        }
        .sorted { $0.date > $1.date }
        .prefix(90).map { $0 }
    }

    /// Today's check-in in the shape the Today cards use.
    var checkIn: CheckInDTO {
        let log = day()
        return CheckInDTO(mood: (log["mood"] as? NSNumber)?.intValue, energy: (log["energy"] as? NSNumber)?.intValue,
                          sleep: (log["sleepHours"] as? NSNumber)?.doubleValue, water: (log["water"] as? NSNumber)?.intValue ?? 0,
                          coffee: (log["coffee"] as? NSNumber)?.intValue ?? 0, waterTarget: waterTarget, sleepTarget: sleepTarget,
                          steps: nil)
    }

    var taskCards: [TaskDTO] {
        todayTasks.map { task in
            TaskDTO(id: task.id, title: task.title, done: task.done, priority: task.priority, overdue: task.overdue,
                    due: task.due.map(Stamp.relative) ?? "")
        }
    }

    var habitCards: [HabitDTO] {
        let key = Stamp.dayKey(Date())
        return todayHabits.map { HabitDTO(id: $0.id, name: $0.name, symbol: $0.symbol, done: $0.completions.contains(key), streak: streak($0)) }
    }

    struct Fact { var key: String; var value: String; var updated: Date }

    var memory: [Fact] {
        (data["memory"] as? [[String: Any]] ?? []).compactMap { item in
            guard let key = item["key"] as? String, let value = item["value"] as? String else { return nil }
            return Fact(key: key, value: value, updated: Stamp.date(item["updatedAt"]) ?? .distantPast)
        }
        .sorted { $0.updated > $1.updated }
    }

    /// The Google Home board, as set up on the Mac (synced by the Mac as "homeDevices").
    var homeDevices: [HomeDeviceDTO] {
        (data["homeDevices"] as? [[String: Any]] ?? []).compactMap { item in
            guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
            return HomeDeviceDTO(id: id, name: name, room: item["room"] as? String ?? "", kind: item["kind"] as? String ?? "light",
                                 reply: nil, level: nil, busy: false)
        }
    }

    // MARK: Changing

    @discardableResult
    func addTask(_ title: String, due: Date? = nil, priority: Bool = false) -> String {
        let id = UUID().uuidString
        var item: [String: Any] = ["id": id, "title": title, "notes": "", "isPriority": priority,
                                   "createdAt": Stamp.string(Date())]
        // Like the Mac's quick add on Today: due today unless a day was given.
        item["due"] = Stamp.string(due ?? Date())
        var list = data["tasks"] as? [[String: Any]] ?? []
        list.append(item)
        data["tasks"] = list
        changed()
        return id
    }

    func setTask(_ id: String, done: Bool) {
        editTask(id) { item in
            if done { item["completedAt"] = Stamp.string(Date()) } else { item.removeValue(forKey: "completedAt") }
        }
    }

    /// Changes a task from the editor. A nil due date means no day.
    func updateTask(_ id: String, title: String, notes: String, due: Date?, priority: Bool) {
        editTask(id) { item in
            item["title"] = title
            item["notes"] = notes
            item["isPriority"] = priority
            if let due { item["due"] = Stamp.string(due) } else { item.removeValue(forKey: "due") }
        }
    }

    /// A new habit in the Mac's shape (every key its Habit needs, including the life area).
    func addHabit(name: String, symbol: String, area: String, weekdays: Set<Int>) {
        var list = data["habits"] as? [[String: Any]] ?? []
        list.append(["id": UUID().uuidString, "name": name, "symbol": symbol, "area": area,
                     "weekdays": weekdays.sorted(), "createdAt": Stamp.string(Date()), "archived": false,
                     "completions": [String]()])
        data["habits"] = list
        changed()
    }

    /// Stops showing a habit (kept with its history, as the Mac's Archive does).
    func archiveHabit(_ id: String) {
        var list = data["habits"] as? [[String: Any]] ?? []
        guard let index = list.firstIndex(where: { $0["id"] as? String == id }) else { return }
        list[index]["archived"] = true
        data["habits"] = list
        changed()
    }

    func setPriority(_ id: String, _ on: Bool) {
        editTask(id) { $0["isPriority"] = on }
    }

    /// Moves a task to another day (keeps it open).
    func moveTask(_ id: String, to date: Date) {
        editTask(id) { $0["due"] = Stamp.string(date) }
    }

    /// Open tasks due tomorrow, for the evening "Tomorrow" card.
    var tomorrowCards: [TaskDTO] {
        guard let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) else { return [] }
        return tasks.filter { task in
            guard !task.done, let due = task.due else { return false }
            return Calendar.current.isDate(due, inSameDayAs: tomorrow)
        }
        .map { TaskDTO(id: $0.id, title: $0.title, done: false, priority: $0.priority, overdue: false, due: "Tomorrow") }
    }

    func toggleTask(_ id: String) {
        guard let task = tasks.first(where: { $0.id == id }) else { return }
        setTask(id, done: !task.done)
    }

    func deleteTask(_ id: String) {
        var list = data["tasks"] as? [[String: Any]] ?? []
        list.removeAll { $0["id"] as? String == id }
        data["tasks"] = list
        changed()
    }

    private func editTask(_ id: String, _ change: (inout [String: Any]) -> Void) {
        var list = data["tasks"] as? [[String: Any]] ?? []
        guard let index = list.firstIndex(where: { $0["id"] as? String == id }) else { return }
        change(&list[index])
        data["tasks"] = list
        changed()
    }

    func setHabit(_ id: String, done: Bool, on date: Date = Date()) {
        var list = data["habits"] as? [[String: Any]] ?? []
        guard let index = list.firstIndex(where: { $0["id"] as? String == id }) else { return }
        var ticks = Set(list[index]["completions"] as? [String] ?? [])
        if done { ticks.insert(Stamp.dayKey(date)) } else { ticks.remove(Stamp.dayKey(date)) }
        list[index]["completions"] = ticks.sorted()
        data["habits"] = list
        changed()
    }

    /// True if the habit was ticked yesterday.
    func doneYesterday(_ id: String) -> Bool {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) else { return false }
        return habits.first { $0.id == id }?.completions.contains(Stamp.dayKey(yesterday)) ?? false
    }

    func toggleYesterday(_ id: String) {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) else { return }
        setHabit(id, done: !doneYesterday(id), on: yesterday)
    }

    func toggleHabit(_ id: String) {
        guard let habit = habits.first(where: { $0.id == id }) else { return }
        setHabit(id, done: !habit.completions.contains(Stamp.dayKey(Date())))
    }

    /// Sets check-in and journal fields for a day ("mood", "energy", "sleepHours", "water", "coffee",
    /// "note", "gratitude"). nil clears the optional ones.
    func setDay(_ fields: [String: Any?], on date: Date = Date()) {
        var days = data["days"] as? [String: Any] ?? [:]
        var log = days[Stamp.dayKey(date)] as? [String: Any] ?? [:]
        // Every key the Mac's DayLog needs.
        for (key, empty) in [("water", 0 as Any), ("coffee", 0 as Any), ("note", "" as Any), ("gratitude", "" as Any)] where log[key] == nil {
            log[key] = empty
        }
        for (key, value) in fields {
            if let value { log[key] = value } else { log.removeValue(forKey: key) }
        }
        days[Stamp.dayKey(date)] = log
        data["days"] = days
        changed()
    }

    func remember(_ key: String, _ value: String) {
        var list = data["memory"] as? [[String: Any]] ?? []
        if let index = list.firstIndex(where: { ($0["key"] as? String)?.caseInsensitiveCompare(key) == .orderedSame }) {
            list[index]["value"] = value
            list[index]["updatedAt"] = Stamp.string(Date())
        } else {
            list.append(["id": UUID().uuidString, "key": key, "value": value, "updatedAt": Stamp.string(Date())])
        }
        data["memory"] = list
        changed()
    }

    // MARK: Widgets

    func publishWidget() {
        let open = todayTasks.filter { !$0.done }
        let habits = habitCards
        WidgetSnapshot.update { snapshot in
            snapshot.tasksLeft = open.count
            snapshot.tasks = Array(open.prefix(4).map(\.title))
            snapshot.habitsTotal = habits.count
            snapshot.habitsLeft = habits.filter { !$0.done }.count
        }
    }
}

/// Dates and day keys exactly as the Mac writes them (ISO 8601, "yyyy-MM-dd" in local time).
enum Stamp {
    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    private static let isoFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func string(_ date: Date) -> String { iso.string(from: date) }

    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return iso.date(from: text) ?? isoFraction.date(from: text)
    }

    static func dayKey(_ date: Date) -> String { dayFormatter.string(from: date) }

    /// The day a "yyyy-MM-dd" key stands for.
    static func day(_ key: String) -> Date? { dayFormatter.date(from: key) }

    /// "Today", "Tomorrow", "Friday", "3 Jan", as the Mac labels due dates.
    static func relative(_ date: Date) -> String {
        let calendar = Calendar.current
        let delta = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: date)).day ?? 0
        switch delta {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case 2...6: return date.formatted(.dateTime.weekday(.wide))
        default: return date.formatted(.dateTime.day().month(.abbreviated))
        }
    }
}

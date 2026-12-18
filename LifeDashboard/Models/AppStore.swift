import SwiftUI
import Combine

/// Single source of truth. Everything lives in one Codable value that is written
/// to ~/Library/Application Support/LifeDashboard/data.json shortly after any change.
final class AppStore: ObservableObject {
    static let shared = AppStore()

    @Published var data: AppData {
        didSet { scheduleSave() }
    }
    @Published var saveError: String? = nil

    let folderURL: URL
    let fileURL: URL
    private var pendingSave: DispatchWorkItem?

    private init() {
        let manager = FileManager.default
        let base = (try? manager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? manager.homeDirectoryForCurrentUser
        let folder = base.appendingPathComponent("LifeDashboard", isDirectory: true)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("data.json")
        folderURL = folder
        fileURL = file

        var needsFirstSave = false
        if manager.fileExists(atPath: file.path) {
            if let loaded = AppStore.read(file) {
                data = loaded
            } else {
                // Unreadable file: keep it aside rather than overwrite it.
                let stamp = Int(Date().timeIntervalSince1970)
                let aside = folder.appendingPathComponent("data-unreadable-\(stamp).json")
                try? manager.moveItem(at: file, to: aside)
                data = AppStore.starter()
                needsFirstSave = true
            }
        } else {
            data = AppStore.starter()
            needsFirstSave = true
        }
        if needsFirstSave { saveNow() }

        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.saveNow()
        }
    }

    // MARK: Persistence

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func read(_ url: URL) -> AppData? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        return try? decoder().decode(AppData.self, from: raw)
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            let raw = try AppStore.encoder().encode(data)
            try raw.write(to: fileURL, options: .atomic)
            if saveError != nil { saveError = nil }
        } catch {
            saveError = error.localizedDescription
        }
    }

    // MARK: Account sync

    /// Everything, as plain JSON, for saving to the Life Dashboard account.
    func syncPayload() throws -> Any {
        try JSONSerialization.jsonObject(with: AppStore.encoder().encode(data))
    }

    /// Takes data saved on the account (from this or another Mac, or joined with the iPhone's
    /// changes). The current data is backed up first when it's being replaced wholesale, and
    /// settings that only make sense on this Mac are kept.
    func applySynced(_ object: Any, backup: Bool = true) throws {
        let raw = try JSONSerialization.data(withJSONObject: object)
        var incoming = try AppStore.decoder().decode(AppData.self, from: raw)
        incoming.settings.joeyFolder = data.settings.joeyFolder
        incoming.settings.joeyServerURL = data.settings.joeyServerURL
        if backup { backupCurrent() }
        data = incoming
        UserDefaults.standard.set(false, forKey: "sampleDataLoaded")
    }

    func exportedData() throws -> Data {
        try AppStore.encoder().encode(data)
    }

    /// Replaces everything with the contents of an exported file. The current
    /// data is copied to a backup file first.
    func importData(_ raw: Data) throws {
        let decoded = try AppStore.decoder().decode(AppData.self, from: raw)
        backupCurrent()
        data = decoded
        UserDefaults.standard.set(false, forKey: "sampleDataLoaded")
    }

    @discardableResult
    func backupCurrent() -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let url = folderURL.appendingPathComponent("backup-\(formatter.string(from: Date())).json")
        guard let raw = try? AppStore.encoder().encode(data) else { return nil }
        do {
            try raw.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// The newest automatic backup, if there is one.
    var latestBackupURL: URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix("backup-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .last
    }

    /// Puts back the data from the newest backup. Returns false when there is nothing to restore.
    @discardableResult
    func restoreLatestBackup() -> Bool {
        guard let url = latestBackupURL, let restored = AppStore.read(url) else { return false }
        data = restored
        try? FileManager.default.removeItem(at: url)
        UserDefaults.standard.set(false, forKey: "sampleDataLoaded")
        return true
    }

    func eraseEverything() {
        backupCurrent()
        let settings = data.settings
        var fresh = AppData()
        fresh.settings = settings
        data = fresh
        UserDefaults.standard.set(false, forKey: "sampleDataLoaded")
    }

    func loadDemoData() {
        backupCurrent()
        data = DemoData.make(settings: data.settings)
        UserDefaults.standard.set(true, forKey: "sampleDataLoaded")
    }

    // MARK: Starter content

    static func starter() -> AppData {
        var fresh = AppData()
        fresh.settings.name = "Joey"
        fresh.settings.city = defaultCity()
        let now = Date()
        fresh.habits = [
            Habit(name: "Move for 30 minutes", symbol: "figure.walk", area: .health,
                  weekdays: Habit.everyDay, createdAt: now, archived: false, completions: []),
            Habit(name: "Read 20 pages", symbol: "book.fill", area: .mind,
                  weekdays: Habit.everyDay, createdAt: now, archived: false, completions: []),
            Habit(name: "Lights out by 11", symbol: "moon.fill", area: .health,
                  weekdays: Habit.everyDay, createdAt: now, archived: false, completions: [])
        ]
        return fresh
    }

    /// Best guess at a weather city from the Mac's time zone ("Australia/Sydney" → "Sydney").
    static func defaultCity() -> String {
        let identifier = TimeZone.current.identifier
        guard let last = identifier.split(separator: "/").last else { return "" }
        return last.replacingOccurrences(of: "_", with: " ")
    }

    // MARK: Day logs

    func log(_ date: Date = Date()) -> DayLog {
        data.days[Day.key(date)] ?? DayLog()
    }

    func updateLog(_ date: Date = Date(), _ change: (inout DayLog) -> Void) {
        let key = Day.key(date)
        var entry = data.days[key] ?? DayLog()
        change(&entry)
        if entry.isEmpty {
            if data.days[key] != nil { data.days.removeValue(forKey: key) }
        } else if data.days[key] != entry {
            data.days[key] = entry
        }
    }

    func logBinding(_ date: Date) -> Binding<DayLog> {
        Binding(
            get: { self.log(date) },
            set: { newValue in self.updateLog(date) { $0 = newValue } }
        )
    }

    // MARK: Habits

    var activeHabits: [Habit] {
        data.habits.filter { !$0.archived }
    }

    /// Habits that count on a given day: scheduled for that weekday and already
    /// in existence then (or ticked off anyway).
    func habits(scheduledOn date: Date) -> [Habit] {
        activeHabits.filter { habit in
            guard habit.isScheduled(on: date) else { return false }
            return Day.start(date) >= Day.start(habit.createdAt) || habit.isDone(on: date)
        }
    }

    func toggleHabit(_ id: UUID, on date: Date = Date()) {
        guard let index = data.habits.firstIndex(where: { $0.id == id }) else { return }
        let key = Day.key(date)
        if data.habits[index].completions.contains(key) {
            data.habits[index].completions.remove(key)
        } else {
            data.habits[index].completions.insert(key)
        }
    }

    func saveHabit(_ habit: Habit) {
        if let index = data.habits.firstIndex(where: { $0.id == habit.id }) {
            data.habits[index] = habit
        } else {
            data.habits.append(habit)
        }
    }

    func deleteHabit(_ id: UUID) {
        data.habits.removeAll { $0.id == id }
    }

    /// Share of scheduled habits completed on a day (nil when nothing was scheduled).
    func habitCompletion(on date: Date) -> Double? {
        let scheduled = habits(scheduledOn: date)
        guard !scheduled.isEmpty else { return nil }
        let done = scheduled.filter { $0.isDone(on: date) }.count
        return Double(done) / Double(scheduled.count)
    }

    // MARK: Tasks

    @discardableResult
    func addTask(_ title: String, due: Date? = nil, area: LifeArea? = nil, priority: Bool = false) -> TaskItem? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let task = TaskItem(title: trimmed, notes: "", area: area, due: due, isPriority: priority,
                            createdAt: Date(), completedAt: nil)
        data.tasks.append(task)
        return task
    }

    func toggleTask(_ id: UUID) {
        guard let index = data.tasks.firstIndex(where: { $0.id == id }) else { return }
        data.tasks[index].completedAt = data.tasks[index].isDone ? nil : Date()
    }

    func saveTask(_ task: TaskItem) {
        if let index = data.tasks.firstIndex(where: { $0.id == task.id }) {
            data.tasks[index] = task
        } else {
            data.tasks.append(task)
        }
    }

    func deleteTask(_ id: UUID) {
        data.tasks.removeAll { $0.id == id }
    }

    /// What belongs on today's list: anything due today or earlier, plus starred tasks,
    /// plus whatever was finished today so it can be seen crossed off.
    var todayTasks: [TaskItem] {
        let today = Day.start(Date())
        return data.tasks.filter { task in
            if let done = task.completedAt {
                return Day.isSameDay(done, today)
            }
            if let due = task.due, Day.start(due) <= today { return true }
            return task.isPriority
        }
        .sorted { a, b in
            if a.isDone != b.isDone { return !a.isDone }
            if a.isPriority != b.isPriority { return a.isPriority }
            return (a.due ?? .distantFuture) < (b.due ?? .distantFuture)
        }
    }

    func tasksCompleted(on date: Date) -> Int {
        data.tasks.filter { task in
            guard let done = task.completedAt else { return false }
            return Day.isSameDay(done, date)
        }.count
    }

    // MARK: Goals

    var activeGoals: [Goal] {
        data.goals.filter { !$0.isComplete }
    }

    func saveGoal(_ goal: Goal) {
        if let index = data.goals.firstIndex(where: { $0.id == goal.id }) {
            data.goals[index] = goal
        } else {
            data.goals.append(goal)
        }
    }

    func deleteGoal(_ id: UUID) {
        data.goals.removeAll { $0.id == id }
    }

    // MARK: Metrics

    func saveMetric(_ metric: Metric) {
        if let index = data.metrics.firstIndex(where: { $0.id == metric.id }) {
            data.metrics[index] = metric
        } else {
            data.metrics.append(metric)
        }
    }

    func deleteMetric(_ id: UUID) {
        data.metrics.removeAll { $0.id == id }
    }

    /// Logs a value for today, replacing an earlier entry from the same day.
    func logMetric(_ id: UUID, value: Double, on date: Date = Date()) {
        guard let index = data.metrics.firstIndex(where: { $0.id == id }) else { return }
        data.metrics[index].entries.removeAll { Day.isSameDay($0.date, date) }
        data.metrics[index].entries.append(MetricEntry(date: date, value: value))
    }

    // MARK: Focus

    func logFocus(minutes: Int, label: String, area: LifeArea?, start: Date) {
        guard minutes > 0 else { return }
        data.focus.append(FocusSession(start: start, minutes: minutes, label: label, area: area))
    }

    func focusSessions(on date: Date) -> [FocusSession] {
        data.focus.filter { Day.isSameDay($0.start, date) }.sorted { $0.start < $1.start }
    }

    func focusMinutes(on date: Date) -> Int {
        focusSessions(on: date).reduce(0) { $0 + $1.minutes }
    }

    // MARK: Life wheel

    func wheelScore(_ area: LifeArea) -> Int {
        data.wheel[area.rawValue] ?? 0
    }

    func setWheelScore(_ area: LifeArea, _ score: Int) {
        let clamped = min(max(score, 0), 10)
        if clamped == 0 {
            data.wheel.removeValue(forKey: area.rawValue)
        } else {
            data.wheel[area.rawValue] = clamped
        }
        data.wheelUpdatedAt = Date()
    }

    var wheelIsRated: Bool {
        !data.wheel.isEmpty
    }
}

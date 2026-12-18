import SwiftUI

/// Steps and sleep from Apple Health.
///
/// macOS has no Health store: Apple's HealthKit only holds data on iPhone, iPad, Watch and
/// Vision Pro, and a Mac app is not allowed to read it. So the numbers arrive one of two ways:
///   1. a small text file an iPhone Shortcut appends to in iCloud Drive each day, which this
///      class watches, and
///   2. a one-off import of the "Export All Health Data" archive from the Health app, for history.
/// Steps land in a metric called "Steps"; sleep fills in each day's check-in.
final class HealthBridge: NSObject, ObservableObject {
    static let shared = HealthBridge()

    @Published private(set) var lastSync: Date? = nil
    @Published private(set) var lastSummary = ""
    @Published private(set) var isImporting = false
    @Published private(set) var importProgress = ""

    private var timer: Timer?
    private var lastFileStamp: Date? = nil

    /// Where the iPhone Shortcut's file is looked for, in order.
    static var defaultFiles: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent("Library/Mobile Documents/iCloud~is~workflow~my~workflows/Documents/LifeDashboard/health.csv"),
            home.appendingPathComponent("Library/Mobile Documents/iCloud~is~workflow~my~workflows/Documents/health.csv"),
            home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/LifeDashboard/health.csv")
        ]
    }

    private var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "healthSyncEnabled") }
        set { UserDefaults.standard.set(newValue, forKey: "healthSyncEnabled") }
    }

    private var chosenPath: String {
        get { UserDefaults.standard.string(forKey: "healthFilePath") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "healthFilePath") }
    }

    var isConnected: Bool { isEnabled }

    /// True once real numbers have arrived from the Shortcut's file or a Health export.
    var hasData: Bool {
        UserDefaults.standard.bool(forKey: "healthHasData")
    }

    var watchedFile: URL? {
        if !chosenPath.isEmpty { return URL(fileURLWithPath: chosenPath) }
        return HealthBridge.defaultFiles.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private override init() {
        super.init()
        if isEnabled { startWatching() }
    }

    // MARK: The Shortcut's file

    /// Starts reading the Shortcut's file. Touching iCloud Drive makes macOS ask once for permission.
    @MainActor
    func connect(file: URL? = nil) {
        if let file { chosenPath = file.path }
        isEnabled = true
        lastFileStamp = nil
        objectWillChange.send()
        startWatching()
    }

    @MainActor
    func disconnect() {
        isEnabled = false
        timer?.invalidate()
        timer = nil
        objectWillChange.send()
    }

    private func startWatching() {
        timer?.invalidate()
        let ticker = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncNow() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
        Task { @MainActor in self.syncNow() }
    }

    /// Reads the file if it changed. Each line is `date,kind,value`, for example
    /// `2026-10-09,steps,8423` or `2026-10-09,sleep,7.5` (sleep in hours).
    @MainActor
    func syncNow() {
        guard isEnabled else { return }
        guard let file = watchedFile else {
            lastSummary = "Waiting for the iPhone Shortcut to create health.csv in iCloud Drive."
            return
        }
        let stamp = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let stamp, stamp == lastFileStamp { return }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            lastSummary = "The health file is there but couldn't be read. It may still be downloading from iCloud."
            return
        }
        lastFileStamp = stamp

        var steps: [String: Double] = [:]
        var sleep: [String: Double] = [:]
        for line in text.split(whereSeparator: { $0.isNewline }) {
            let fields = line.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"\t")) }
            guard fields.count >= 3, let key = HealthBridge.dayKey(from: fields[0]) else { continue }
            // Shortcuts may write "8,423", which the split above breaks in two, so rejoin the rest.
            let rest = fields[2...].joined()
            switch fields[1].lowercased() {
            case "steps", "step", "stepcount":
                let digits = rest.filter { $0.isNumber || $0 == "." }
                if let value = Double(digits), value >= 0 { steps[key] = value.rounded() }
            case "sleep", "sleep_hours", "sleephours", "sleep_minutes":
                if let hours = HealthBridge.sleepHours(from: rest), hours > 0.5, hours < 20 { sleep[key] = hours }
            default:
                continue
            }
        }
        apply(steps: steps, sleep: sleep)
        lastSync = Date()
        lastSummary = "Read \(steps.count) days of steps and \(sleep.count) nights of sleep from \(file.lastPathComponent)."
    }

    /// Accepts 2026-10-09, 9/10/2026-style dates from Shortcuts, or ISO timestamps.
    private static func dayKey(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.count >= 10, Day.date(fromKey: String(trimmed.prefix(10))) != nil {
            return String(trimmed.prefix(10))
        }
        for format in ["d/M/yyyy", "d MMM yyyy", "MMM d, yyyy", "d-M-yyyy"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_AU")
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return Day.key(date) }
        }
        return nil
    }

    /// Sleep as hours, however the Shortcut wrote it: "7.5", "7:30:00", "7 hr 30 min",
    /// or a bare count of minutes or seconds (anything over 24 can't be hours).
    static func sleepHours(from text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.contains(":") {
            let parts = trimmed.split(separator: ":").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count >= 2 else { return nil }
            return parts[0] + parts[1] / 60
        }
        if let plain = Double(trimmed) {
            if plain <= 24 { return plain }
            if plain <= 1440 { return plain / 60 }
            return plain / 3600
        }
        let numbers = trimmed.split(whereSeparator: { !$0.isNumber && $0 != "." }).compactMap { Double($0) }
        guard let first = numbers.first else { return nil }
        let lower = trimmed.lowercased()
        if lower.contains("h") { return first + (numbers.count > 1 ? numbers[1] / 60 : 0) }
        if lower.contains("m") { return first / 60 }
        return nil
    }

    /// Writes steps into the "Steps" metric and sleep into each day's check-in.
    @MainActor
    private func apply(steps: [String: Double], sleep: [String: Double]) {
        if !steps.isEmpty || !sleep.isEmpty {
            UserDefaults.standard.set(true, forKey: "healthHasData")
        }
        let store = AppStore.shared
        if !steps.isEmpty {
            var data = store.data
            var index = data.metrics.firstIndex { $0.name.caseInsensitiveCompare("Steps") == .orderedSame }
            if index == nil {
                data.metrics.append(Metric(name: "Steps", unit: "steps", symbol: "figure.walk", area: .health,
                                           higherIsBetter: true, entries: []))
                index = data.metrics.count - 1
            }
            if let index {
                var entries = data.metrics[index].entries
                var byDay: [String: Int] = [:]
                for (position, entry) in entries.enumerated() { byDay[Day.key(entry.date)] = position }
                for (key, value) in steps {
                    guard let day = Day.date(fromKey: key) else { continue }
                    if let position = byDay[key] {
                        entries[position].value = value
                    } else {
                        entries.append(MetricEntry(date: day.addingTimeInterval(12 * 3600), value: value))
                    }
                }
                data.metrics[index].entries = entries
            }
            for (key, hours) in sleep where hours > 0 {
                var log = data.days[key] ?? DayLog()
                log.sleepHours = (hours * 10).rounded() / 10
                data.days[key] = log
            }
            store.data = data
        } else if !sleep.isEmpty {
            var data = store.data
            for (key, hours) in sleep where hours > 0 {
                var log = data.days[key] ?? DayLog()
                log.sleepHours = (hours * 10).rounded() / 10
                data.days[key] = log
            }
            store.data = data
        }
    }

    /// Steps and sleep read from Apple Health by the iPhone app and sent across.
    /// Returns how many days of each were taken in.
    @MainActor
    func applyFromPhone(steps: [String: Double], sleep: [String: Double]) -> (steps: Int, sleep: Int) {
        var goodSteps: [String: Double] = [:]
        for (key, value) in steps where Day.date(fromKey: key) != nil && value.isFinite && value >= 0 && value < 500_000 {
            goodSteps[key] = value.rounded()
        }
        var goodSleep: [String: Double] = [:]
        for (key, value) in sleep where Day.date(fromKey: key) != nil && value.isFinite && value > 0 && value <= 20 {
            goodSleep[key] = value
        }
        apply(steps: goodSteps, sleep: goodSleep)
        if !goodSteps.isEmpty || !goodSleep.isEmpty {
            lastSync = Date()
            lastSummary = "Your iPhone sent \(goodSteps.count) days of steps and \(goodSleep.count) nights of sleep."
            UserDefaults.standard.set(true, forKey: "healthFromPhone")
        }
        return (goodSteps.count, goodSleep.count)
    }

    /// True once the iPhone app has sent Health data at least once.
    var arrivesFromPhone: Bool {
        UserDefaults.standard.bool(forKey: "healthFromPhone")
    }

    /// Today's steps, if Health has supplied them.
    @MainActor
    var stepsToday: Int? {
        guard let metric = AppStore.shared.data.metrics.first(where: { $0.name.caseInsensitiveCompare("Steps") == .orderedSame }),
              let entry = metric.entries.first(where: { Day.isSameDay($0.date, Date()) }) else { return nil }
        return Int(entry.value)
    }

    // MARK: Importing a Health export

    /// Imports `export.zip` (or the `export.xml` inside it) from the Health app's
    /// "Export All Health Data". Only steps and sleep are read; the file is not changed.
    @MainActor
    func importExport(from url: URL) {
        guard !isImporting else { return }
        isImporting = true
        importProgress = "Opening the export"
        Task {
            let result = await HealthBridge.readExport(url) { message in
                Task { @MainActor in self.importProgress = message }
            }
            await MainActor.run {
                self.isImporting = false
                switch result {
                case .success(let totals):
                    self.apply(steps: totals.steps, sleep: totals.sleep)
                    self.lastSync = Date()
                    self.importProgress = ""
                    self.lastSummary = "Imported \(totals.steps.count) days of steps and \(totals.sleep.count) nights of sleep from the Health export."
                case .failure(let problem):
                    self.importProgress = ""
                    self.lastSummary = problem.message
                }
            }
        }
    }

    struct ImportProblem: Error {
        var message: String
    }

    struct Totals {
        var steps: [String: Double]
        var sleep: [String: Double]
    }

    private static func readExport(_ url: URL, progress: @escaping (String) -> Void) async -> Result<Totals, ImportProblem> {
        var xmlURL = url
        var scratch: URL? = nil
        if url.pathExtension.lowercased() == "zip" {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("health-export-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            scratch = folder
            progress("Unpacking the archive")
            let unzip = await Shell.run("/usr/bin/unzip", ["-o", "-q", url.path, "-d", folder.path], timeout: 600)
            guard unzip.status == 0 || unzip.status == 1 else {
                return .failure(ImportProblem(message: "Couldn't unpack that archive."))
            }
            let candidates = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
            guard let found = candidates.first(where: { $0.lastPathComponent.lowercased() == "export.xml" })
                ?? candidates.first(where: { $0.pathExtension.lowercased() == "xml" && !$0.lastPathComponent.lowercased().contains("cda") }) else {
                return .failure(ImportProblem(message: "There's no export.xml in that archive. Use Export All Health Data in the Health app."))
            }
            xmlURL = found
        }
        defer {
            if let scratch { try? FileManager.default.removeItem(at: scratch) }
        }

        progress("Reading steps and sleep")
        let reader = HealthExportReader(progress: progress)
        let outcome: Totals? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let stream = InputStream(url: xmlURL) else {
                    continuation.resume(returning: nil)
                    return
                }
                let parser = XMLParser(stream: stream)
                parser.delegate = reader
                parser.parse()
                continuation.resume(returning: reader.totals())
            }
        }
        guard let outcome, !(outcome.steps.isEmpty && outcome.sleep.isEmpty) else {
            return .failure(ImportProblem(message: "No steps or sleep were found in that file."))
        }
        return .success(outcome)
    }
}

/// Streams through Health's export.xml, keeping only daily step totals and nightly sleep.
/// When several devices recorded the same day (phone and watch), the largest single source
/// is used rather than adding them together, which would double-count.
private final class HealthExportReader: NSObject, XMLParserDelegate {
    private var steps: [String: [String: Double]] = [:]
    private var sleep: [String: [String: Double]] = [:]
    private var seen = 0
    private let progress: (String) -> Void
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter
    }()
    private let cutoff = Day.adding(-730, to: Date())

    init(progress: @escaping (String) -> Void) {
        self.progress = progress
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        guard elementName == "Record", let type = attributeDict["type"] else { return }
        let isSteps = type == "HKQuantityTypeIdentifierStepCount"
        let isSleep = type == "HKCategoryTypeIdentifierSleepAnalysis"
        guard isSteps || isSleep else { return }
        seen += 1
        if seen % 50_000 == 0 { progress("Read \(seen / 1000)k records") }

        guard let startText = attributeDict["startDate"], let endText = attributeDict["endDate"] else { return }
        // Day keys can be cut straight from the text for steps; no need to parse every date.
        let source = attributeDict["sourceName"] ?? "Unknown"
        if isSteps {
            guard startText.count >= 10, let value = Double(attributeDict["value"] ?? "") else { return }
            let key = String(startText.prefix(10))
            steps[key, default: [:]][source, default: 0] += value
        } else {
            let value = attributeDict["value"] ?? ""
            guard value.contains("Asleep") else { return }
            guard let start = formatter.date(from: startText), let end = formatter.date(from: endText),
                  end > start, end > cutoff else { return }
            // A night belongs to the day you woke up on.
            let key = String(endText.prefix(10))
            sleep[key, default: [:]][source, default: 0] += end.timeIntervalSince(start) / 3600
        }
    }

    func totals() -> HealthBridge.Totals {
        let cutoffKey = Day.key(cutoff)
        var stepTotals: [String: Double] = [:]
        for (key, sources) in steps where key >= cutoffKey {
            stepTotals[key] = (sources.values.max() ?? 0).rounded()
        }
        var sleepTotals: [String: Double] = [:]
        for (key, sources) in sleep {
            let hours = sources.values.max() ?? 0
            if hours > 0.5, hours < 20 { sleepTotals[key] = hours }
        }
        return HealthBridge.Totals(steps: stepTotals, sleep: sleepTotals)
    }
}

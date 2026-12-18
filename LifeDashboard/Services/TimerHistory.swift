import Foundation

// MARK: - Timers and stopwatch, day by day (13 Dec daily feature)

/// A small per-day tally of Joey's kitchen timers that rang (Services/JoeyTimers.swift) and of
/// the ⌘K stopwatch (Services/Launcher/LauncherLog.swift): how many timers finished and their
/// minutes, and how long the stopwatch timed and how many laps it took.
///
/// Only numbers are kept, never timer names, in UserDefaults on this Mac (timers.history.*), for
/// the last 120 days. Cancelled timers don't count; a stopwatch run counts when it's stopped, and
/// laps count as they're taken. The nightly recap reads it for its "Timers" line
/// (TapIn/NightlyRecap.swift, recap.timers, off at first). Nothing here is sent anywhere.
@MainActor
final class TimerHistory: ObservableObject {
    static let shared = TimerHistory()

    private enum K {
        static let timers = "timers.history.timers"
        static let timerSeconds = "timers.history.timerSeconds"
        static let watchSeconds = "timers.history.watchSeconds"
        static let laps = "timers.history.laps"
    }

    /// How many days are kept.
    private static let keepDays = 120

    /// Per day ("yyyy-MM-dd"): timers that rang, their seconds, stopwatch seconds and laps.
    @Published private(set) var timers: [String: Int]
    @Published private(set) var timerSeconds: [String: Int]
    @Published private(set) var watchSeconds: [String: Int]
    @Published private(set) var laps: [String: Int]

    private init() {
        let d = UserDefaults.standard
        timers = d.dictionary(forKey: K.timers) as? [String: Int] ?? [:]
        timerSeconds = d.dictionary(forKey: K.timerSeconds) as? [String: Int] ?? [:]
        watchSeconds = d.dictionary(forKey: K.watchSeconds) as? [String: Int] ?? [:]
        laps = d.dictionary(forKey: K.laps) as? [String: Int] ?? [:]
    }

    // MARK: Recording

    /// A Joey timer rang (counted on the day it ended).
    func recordTimer(seconds length: TimeInterval, ended: Date = Date()) {
        let day = Day.key(ended)
        timers[day, default: 0] += 1
        timerSeconds[day, default: 0] += max(0, Int(length.rounded()))
        save()
    }

    /// The stopwatch was stopped after running this long (counted on the day it stopped).
    func recordStopwatch(seconds length: TimeInterval, on date: Date = Date()) {
        guard length >= 1 else { return }
        watchSeconds[Day.key(date), default: 0] += Int(length.rounded())
        save()
    }

    /// A stopwatch lap was taken.
    func recordLap(on date: Date = Date()) {
        laps[Day.key(date), default: 0] += 1
        save()
    }

    // MARK: Reading

    func timerCount(on date: Date) -> Int { timers[Day.key(date)] ?? 0 }
    func timerMinutes(on date: Date) -> Int { Int((Double(timerSeconds[Day.key(date)] ?? 0) / 60).rounded()) }
    func stopwatchSeconds(on date: Date) -> Int { watchSeconds[Day.key(date)] ?? 0 }
    func lapCount(on date: Date) -> Int { laps[Day.key(date)] ?? 0 }

    /// The recap line: "Timers: 3 rang (34 min) · Stopwatch: 12 min 30 s timed, 4 laps".
    func recapLine(on date: Date) -> String {
        var parts: [String] = []
        let count = timerCount(on: date)
        if count > 0 {
            let minutes = timerMinutes(on: date)
            parts.append("\(count) \(count == 1 ? "timer" : "timers") rang" + (minutes > 0 ? " (\(minutes) min)" : ""))
        }
        let watch = stopwatchSeconds(on: date)
        let lapCount = self.lapCount(on: date)
        // Today's line also counts a stopwatch still running.
        let running = Day.isSameDay(date, Date()) ? Stopwatch.shared.runningSegment() : 0
        if watch > 0 || lapCount > 0 || running >= 1 {
            var line = "stopwatch \(JoeyTimers.lengthText(Double(watch) + running)) timed"
            if lapCount > 0 { line += ", \(lapCount) \(lapCount == 1 ? "lap" : "laps")" }
            if running >= 1 { line += " (still running)" }
            parts.append(line)
        }
        guard !parts.isEmpty else { return "Timers: none today" }
        return "Timers: " + parts.joined(separator: " · ")
    }

    // MARK: Keeping

    private func save() {
        trim()
        let d = UserDefaults.standard
        d.set(timers, forKey: K.timers)
        d.set(timerSeconds, forKey: K.timerSeconds)
        d.set(watchSeconds, forKey: K.watchSeconds)
        d.set(laps, forKey: K.laps)
    }

    /// Forgets days older than keepDays.
    private func trim() {
        let oldest = Day.key(Day.adding(-Self.keepDays, to: Day.start()))
        timers = timers.filter { $0.key >= oldest }
        timerSeconds = timerSeconds.filter { $0.key >= oldest }
        watchSeconds = watchSeconds.filter { $0.key >= oldest }
        laps = laps.filter { $0.key >= oldest }
    }
}

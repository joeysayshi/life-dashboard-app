import SwiftUI

// MARK: - "Pasta timer?" on the welcome screen's Ask Joey (13 Dec daily feature)

/// When you usually start one of your saved timers around this time of day ("Pasta 12 min" most
/// evenings at about 6:30), the welcome screen's Ask Joey shows it as a starter chip in timer
/// orange: "Pasta timer?". One click asks Joey "Start my pasta timer", and he starts it with its
/// saved length (Services/JoeyTimerPresets.swift), the same as saying it.
///
/// - "Usually" means it was started on at least two different days in the last four weeks within
///   45 minutes either side of now. The one started on the most days wins; on a tie, the one
///   whose usual time is nearest.
/// - It doesn't show while that timer is running, or when it was already started in the last
///   three hours.
/// - Right-click the chip for "Start it now" (no Joey), "Not today" or "Never suggest Pasta".
///
/// To know the usual times, the start time of each named timer is kept (just the name and when,
/// the last 30 per name, up to eight weeks) while "Remember named timers" is on. Nothing else is
/// kept and nothing goes online.
/// Needs "Joey can set timers" and "Remember named timers" (Settings, Joey). Mac-only settings in
/// UserDefaults: welcome.askTimer (the chip, off at first; switch in "Customise the welcome
/// screen", Ask Joey), welcome.askTimer.starts (the start times), welcome.askTimer.skipped (names
/// you said "Never" to) and welcome.askTimer.notToday (names closed for today). Tap In's lock and
/// checks are untouched.
@MainActor
enum WelcomeAskTimer {
    static let starterKey = "welcome.askTimer"
    static let startsKey = "welcome.askTimer.starts"
    static let skippedKey = "welcome.askTimer.skipped"
    static let notTodayKey = "welcome.askTimer.notToday"

    /// How far either side of now a start still counts as "around this time".
    static let window: TimeInterval = 45 * 60
    /// The fewest different days before a timer is "usual".
    static let fewestDays = 2
    /// How far back to look.
    static let lookBackDays = 28
    /// Not offered again this soon after it was started.
    static let restAfterStart: TimeInterval = 3 * 3600

    static var starterOn: Bool { UserDefaults.standard.bool(forKey: starterKey) }

    // MARK: Remembering when timers start

    /// Called by JoeyTimers.add when a named timer starts. Only while "Remember named timers" is on.
    static func noteStarted(label: String) {
        guard JoeyTimerPresets.isOn else { return }
        let name = JoeyTimerPresets.normal(label)
        guard !name.isEmpty else { return }
        var all = starts()
        let cutoff = Date().addingTimeInterval(-56 * 86400)
        var list = (all[name] ?? []).filter { $0 > cutoff }
        list.append(Date())
        all[name] = Array(list.suffix(30))
        // Keep it small: only the 30 names started most recently.
        if all.count > 30 {
            let keep = all.sorted { ($0.value.last ?? .distantPast) > ($1.value.last ?? .distantPast) }.prefix(30)
            all = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: startsKey)
        }
    }

    /// Start times by timer name.
    static func starts() -> [String: [Date]] {
        guard let data = UserDefaults.standard.data(forKey: startsKey),
              let saved = try? JSONDecoder().decode([String: [Date]].self, from: data) else { return [:] }
        return saved
    }

    // MARK: Choosing the chip

    struct Starter {
        let preset: JoeyTimerPresets.Preset
        /// How many different days it was started around now.
        let days: Int
        /// The usual start time today, for the hover text.
        let usual: Date

        var name: String { preset.name.prefix(1).uppercased() + String(preset.name.dropFirst()) }
        var chipText: String { "\(name) timer?" }
        var question: String { "Start my \(preset.name) timer" }
        var help: String {
            let time = usual.formatted(date: .omitted, time: .shortened)
            return "You've started the \(preset.name) timer around \(time) on \(days) days in the last four weeks. One click asks Joey to start it: \(JoeyTimers.lengthText(preset.seconds)). Right-click for more."
        }
    }

    /// Names you've said "Never suggest" to, joined by commas.
    static var skipped: Set<String> {
        Set((UserDefaults.standard.string(forKey: skippedKey) ?? "").split(separator: ",").map(String.init))
    }

    /// Names closed with "Not today": stored as "2026-12-13|pasta,tea".
    static var closedToday: Set<String> {
        let saved = UserDefaults.standard.string(forKey: notTodayKey) ?? ""
        let parts = saved.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0] == dayText(Date()) else { return [] }
        return Set(parts[1].split(separator: ",").map(String.init))
    }

    static func notToday(_ preset: JoeyTimerPresets.Preset) {
        var names = closedToday
        names.insert(preset.id)
        UserDefaults.standard.set(dayText(Date()) + "|" + names.sorted().joined(separator: ","), forKey: notTodayKey)
    }

    static func skip(_ preset: JoeyTimerPresets.Preset) {
        var names = skipped
        names.insert(preset.id)
        UserDefaults.standard.set(names.sorted().joined(separator: ","), forKey: skippedKey)
    }

    private static func dayText(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Minutes since midnight.
    private static func minuteOfDay(_ date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// The saved timer to offer now, or nil when nothing should show.
    static func starter(now: Date = Date()) -> Starter? {
        guard starterOn, JoeyTimers.isOn else { return nil }
        return usual(now: now, skip: skipped.union(closedToday))
    }

    /// The saved timer you usually start around now, whether or not the welcome chip is on.
    /// Also used by the Today screen's chips for their soft orange ring
    /// (Services/JoeyTimerChips.swift). Names in `skip` are left out.
    static func usual(now: Date = Date(), skip: Set<String> = []) -> Starter? {
        guard JoeyTimerPresets.isOn else { return nil }
        let presets = JoeyTimerPresets.shared.presets
        guard !presets.isEmpty else { return nil }
        let all = starts()
        let running = Set(JoeyTimers.shared.items.map { JoeyTimerPresets.normal($0.label) })
        let calendar = Calendar.current
        let since = now.addingTimeInterval(-Double(lookBackDays) * 86400)
        let nowMinute = minuteOfDay(now)
        let windowMinutes = Int(window / 60)

        var best: (starter: Starter, gap: Int)?
        for preset in presets where !skip.contains(preset.id) && !running.contains(preset.id) {
            let times = (all[preset.id] ?? []).filter { $0 > since && $0 <= now }
            // Started a little while ago already: leave it be.
            if let last = times.max(), now.timeIntervalSince(last) < restAfterStart { continue }
            // Starts around this time of day, one per day (the nearest that day).
            var nearestByDay: [String: Int] = [:]
            for time in times {
                var gap = minuteOfDay(time) - nowMinute
                if gap > 720 { gap -= 1440 }
                if gap < -720 { gap += 1440 }
                guard abs(gap) <= windowMinutes else { continue }
                let day = dayText(time)
                if let seen = nearestByDay[day], abs(seen) <= abs(gap) { continue }
                nearestByDay[day] = gap
            }
            guard nearestByDay.count >= fewestDays else { continue }
            let average = nearestByDay.values.reduce(0, +) / nearestByDay.count
            let usual = calendar.date(byAdding: .minute, value: average, to: now) ?? now
            let starter = Starter(preset: preset, days: nearestByDay.count, usual: usual)
            if let current = best {
                if starter.days > current.starter.days
                    || (starter.days == current.starter.days && abs(average) < current.gap) {
                    best = (starter, abs(average))
                }
            } else {
                best = (starter, abs(average))
            }
        }
        return best?.starter
    }
}

/// The switch and "suggest them again", inside WelcomeAskSettings.
struct WelcomeAskTimerSettings: View {
    @AppStorage(WelcomeAskTimer.starterKey) private var on = false
    // Watched so the "Suggest them again" line redraws.
    @AppStorage(WelcomeAskTimer.skippedKey) private var skippedText = ""
    @AppStorage(JoeyTimerPresets.key) private var presetsOn = false
    let enabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $on) {
                Label("\u{201C}Pasta timer?\u{201D} when you usually start a saved timer around now", systemImage: "timer")
            }
            .disabled(!enabled)
            .help("Adds a chip in timer orange when one of your saved timers was started on at least \(WelcomeAskTimer.fewestDays) days in the last four weeks within 45 minutes of now. One click asks Joey to start it with its saved length. Not while it's running or if you started it in the last three hours.")
            if on && !presetsOn {
                Text("Needs \u{201C}Remember named timers\u{201D} in Settings, Joey, under \u{201C}Joey can set timers\u{201D}. Start times are noted from then on.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 28)
            }
            let skipped = skippedText.split(separator: ",").map(String.init)
            if !skipped.isEmpty {
                HStack(spacing: 8) {
                    Text("Not suggested: \(skipped.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: ", ")).")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Suggest them again") { skippedText = "" }
                        .buttonStyle(.borderless)
                        .font(.callout)
                }
                .padding(.leading, 28)
            }
        }
    }
}

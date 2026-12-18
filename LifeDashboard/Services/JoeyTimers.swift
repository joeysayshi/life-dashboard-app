import SwiftUI
import AppKit
import UserNotifications

// MARK: - Timers Joey sets ("Joey, set a pasta timer for 10 minutes")

/// Kitchen-style timers (12 Dec daily feature). Say "Joey, set a timer for 10 minutes", "pasta
/// timer for 12 minutes", "how long left on the pasta?", "add 2 minutes to the pasta" or
/// "cancel the tea timer" and Joey keeps it here, separate from focus blocks. Several can run at
/// once (up to 10), each with its own name.
///
/// While any are running they show on the Today screen in a "Timers" panel (right above Clocks)
/// with the time left, a ring, "+1 min" and cancel. When one ends the Mac plays the Glass sound
/// three times, shows a notification and, while you're home, Joey says "Your pasta timer is
/// done." The list is kept in UserDefaults (joey.timers.list) so timers survive a restart or a
/// self-update; one that ended while the app was closed shows a notification saying when.
///
/// Nothing goes online: it's a list on the Mac and a one-second check while something runs.
/// Mac-only settings in UserDefaults joey.timers (on) and joey.timers.speak (on), in Settings,
/// Joey, "Controlling the Mac". Tap In's lock and checks are untouched.
@MainActor
final class JoeyTimers: ObservableObject {
    static let shared = JoeyTimers()

    nonisolated static let key = "joey.timers"
    nonisolated static let speakKey = "joey.timers.speak"
    nonisolated static let toolName = "set_timer"
    private static let listKey = "joey.timers.list"
    /// The most timers that can run at once.
    static let most = 10

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var speaks: Bool { UserDefaults.standard.object(forKey: speakKey) as? Bool ?? true }

    struct Item: Codable, Identifiable, Hashable {
        var id = UUID()
        /// What it's for ("pasta"), or empty for a plain timer.
        var label: String
        var ends: Date
        /// The whole length, for the ring (grows with "+1 min").
        var length: TimeInterval
        /// True for the "1 more minute" from a finished timer's notification (Services/JoeyTimerDoneButtons.swift):
        /// not counted again in the nightly recap, and its notification says the extra time is up.
        var extra: Bool? = nil
        /// The time left while it's paused (Services/JoeyTimerPause.swift), or nil while it runs.
        /// A paused timer's end keeps moving along with the clock, so it never rings until resumed.
        var paused: TimeInterval? = nil
        /// When it was paused, for the "still paused" nudge (Services/JoeyTimerPause.swift); nil while it runs.
        var pausedAt: Date? = nil
        /// True once the "still paused" nudge has been shown for this pause.
        var nudged: Bool? = nil
    }

    @Published private(set) var items: [Item] = [] {
        didSet { save() }
    }

    private var ticker: Timer?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.listKey),
           let saved = try? JSONDecoder().decode([Item].self, from: data) {
            items = saved
        }
    }

    /// Called at launch: rings anything that ended while the app was closed, and keeps checking.
    func start() {
        check()
        keepTicking()
    }

    // MARK: Changing the list

    @discardableResult
    func add(label: String, seconds: TimeInterval) -> Item? {
        guard items.count < Self.most else { return nil }
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = Item(label: clean, ends: Date().addingTimeInterval(seconds), length: seconds)
        items.append(item)
        items.sort { $0.ends < $1.ends }
        keepTicking()
        // A named timer's length is remembered for next time (Services/JoeyTimerPresets.swift; off at first).
        if !clean.isEmpty { JoeyTimerPresets.shared.noteStarted(label: clean, seconds: seconds) }
        // When it started, so the welcome screen can offer "Pasta timer?" around the usual time (TapIn/WelcomeAskTimer.swift).
        if !clean.isEmpty { WelcomeAskTimer.noteStarted(label: clean) }
        // Ask for notifications now, so the question doesn't wait until the timer rings.
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        return item
    }

    /// "1 more minute" or "5 more minutes" after a timer has rung (Services/JoeyTimerDoneButtons.swift).
    /// Unlike add, it doesn't change the saved length or the "usual time" a timer is started.
    @discardableResult
    func addExtra(label: String, seconds: TimeInterval) -> Item? {
        guard items.count < Self.most, seconds >= 1 else { return nil }
        let item = Item(label: label, ends: Date().addingTimeInterval(seconds), length: seconds, extra: true)
        items.append(item)
        items.sort { $0.ends < $1.ends }
        keepTicking()
        return item
    }

    func cancel(_ item: Item) {
        items.removeAll { $0.id == item.id }
        keepTicking()
    }

    func addTime(_ item: Item, seconds: TimeInterval) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        // A paused timer keeps the extra time for when it carries on.
        if let left = items[index].paused { items[index].paused = left + seconds }
        items[index].ends = items[index].ends.addingTimeInterval(seconds)
        items[index].length += seconds
        items.sort { $0.ends < $1.ends }
    }

    // MARK: Pausing (Services/JoeyTimerPause.swift)

    /// Stops the clock on a running timer, keeping the time left in whole seconds. Returns the
    /// paused timer, or nil if it has already finished or was paused already.
    @discardableResult
    func pause(_ item: Item) -> Item? {
        guard let index = items.firstIndex(where: { $0.id == item.id }), items[index].paused == nil else { return nil }
        let left = max(1, items[index].ends.timeIntervalSinceNow.rounded(.up))
        items[index].paused = left
        items[index].pausedAt = Date()
        items[index].nudged = nil
        items[index].ends = Date().addingTimeInterval(left)
        return items[index]
    }

    /// Starts a paused timer again from where it stopped. Returns it with its new end time.
    @discardableResult
    func resume(_ item: Item) -> Item? {
        guard let index = items.firstIndex(where: { $0.id == item.id }), let left = items[index].paused else { return nil }
        items[index].paused = nil
        items[index].pausedAt = nil
        items[index].nudged = nil
        items[index].ends = Date().addingTimeInterval(left)
        items.sort { $0.ends < $1.ends }
        keepTicking()
        return items.first { $0.id == item.id }
    }

    /// Moves paused timers' end times along with the clock, so they keep their time left and
    /// anything that sorts or filters by end time still sees them as running.
    private func holdPaused(_ now: Date) {
        guard items.contains(where: { $0.paused != nil }) else { return }
        var list = items
        for index in list.indices {
            if let left = list[index].paused { list[index].ends = now.addingTimeInterval(left) }
        }
        list.sort { $0.ends < $1.ends }
        items = list
    }

    /// The time left on a timer: the kept time while paused, otherwise until it ends.
    nonisolated static func left(_ item: Item, now: Date = Date()) -> TimeInterval {
        item.paused ?? item.ends.timeIntervalSince(now)
    }

    /// The timer a name points at: one whose name contains it (or the other way round), or the
    /// only one running when no name is given.
    func find(_ label: String) -> Item? {
        let wanted = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " timer", with: "")
        if wanted.isEmpty || wanted == "timer" { return items.count == 1 ? items.first : nil }
        return items.first { item in
            let name = item.label.lowercased()
            return !name.isEmpty && (name.contains(wanted) || wanted.contains(name))
        }
    }

    // MARK: Ringing

    private func keepTicking() {
        if items.isEmpty {
            ticker?.invalidate()
            ticker = nil
            return
        }
        guard ticker == nil else { return }
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in JoeyTimers.shared.check() }
        }
    }

    private func check() {
        let now = Date()
        // Paused timers keep their time left and never ring (also after a restart).
        holdPaused(now)
        // "Pasta is still paused with 6 min left" after half an hour (Services/JoeyTimerPause.swift; off at first).
        if let index = items.firstIndex(where: { JoeyTimerPause.needsNudge($0, now: now) }) {
            items[index].nudged = true
            JoeyTimerPause.nudge(items[index])
        }
        let done = items.filter { $0.ends <= now }
        guard !done.isEmpty else { return }
        items.removeAll { $0.ends <= now }
        // More than a minute late means it ended while Life Dashboard wasn't running.
        for item in done { ring(item, late: now.timeIntervalSince(item.ends) > 60) }
        keepTicking()
    }

    private func ring(_ item: Item, late: Bool) {
        let name = Self.title(item)
        // Counted for the nightly recap's "Timers" line (Services/TimerHistory.swift; numbers only).
        // An extra minute or five from the notification isn't counted as another timer.
        if item.extra != true { TimerHistory.shared.recordTimer(seconds: item.length, ended: item.ends) }
        if !late {
            Task { @MainActor in
                for _ in 0..<3 {
                    NSSound(named: "Glass")?.play()
                    try? await Task.sleep(nanoseconds: 1_400_000_000)
                }
            }
        }
        let body = late
            ? "It ended at \(item.ends.formatted(date: .omitted, time: .shortened)) while Life Dashboard was closed."
            : item.extra == true
                ? "The extra \(Self.lengthText(item.length)) is up."
                : "Your \(Self.lengthText(item.length)) timer has finished."
        notify(id: item.id, title: "\(name) is done", body: body, buttonsFor: late ? nil : item)
        // Spoken only while you're home, and not for one that ended long ago.
        if !late, Self.speaks, TapIn.shared.state == .home {
            Task { await VoiceOutput.shared.speak("Your \(name.lowercased()) is done.") }
        }
    }

    private func notify(id: UUID, title: String, body: String, buttonsFor item: Item? = nil) {
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            // "1 more minute", "5 more minutes" and "Start again" on the notification (Services/JoeyTimerDoneButtons.swift).
            if let item, JoeyTimerDoneButtons.isOn {
                await JoeyTimerDoneButtons.registerCategory()
                content.categoryIdentifier = joeyTimerDoneCategory
                content.userInfo = JoeyTimerDoneButtons.userInfo(for: item)
            }
            try? await center.add(UNNotificationRequest(identifier: "joey.timer.\(id.uuidString)", content: content, trigger: nil))
        }
    }

    // MARK: Words

    /// "Pasta timer", or "Timer" when it has no name.
    nonisolated static func title(_ item: Item) -> String {
        guard !item.label.isEmpty else { return "Timer" }
        let first = item.label.prefix(1).uppercased() + item.label.dropFirst()
        return item.label.lowercased().hasSuffix("timer") ? first : first + " timer"
    }

    /// "10 min", "1 h 30 min", "45 s", "2 min 30 s".
    nonisolated static func lengthText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600, minutes = (total % 3600) / 60, secs = total % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours) h") }
        if minutes > 0 { parts.append("\(minutes) min") }
        if secs > 0 || parts.isEmpty { parts.append("\(secs) s") }
        return parts.joined(separator: " ")
    }

    /// The time left as a clock: "9:58" or "1:02:03".
    nonisolated static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        let hours = total / 3600, minutes = (total % 3600) / 60, secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: Self.listKey)
        }
    }

    // MARK: Joey's tool

    nonisolated static func toolDefinition() -> [String: Any] {
        ClaudeAPI.tool(toolName, "Kitchen-style timers on this Mac, separate from focus blocks (use focus_timer for work or study blocks). Use it for \u{201C}set a timer for 10 minutes\u{201D}, \u{201C}pasta timer for 12 minutes\u{201D}, \u{201C}how long left on the pasta?\u{201D}, \u{201C}add 2 minutes to the tea\u{201D}, \u{201C}cancel the timer\u{201D}. Several can run at once, each with a short name. When one ends the Mac plays a sound, shows a notification and says it's done, so you don't need to do anything then." + JoeyTimerPresets.toolHint() + JoeyTimerPause.toolHint(), [
            "action": ClaudeAPI.choice("What to do", ["set", "list", "cancel", "add_time"] + JoeyTimerPresets.toolActions + JoeyTimerPause.toolActions),
            "label": ClaudeAPI.string("What the timer is for, in a word or two (\u{201C}pasta\u{201D}, \u{201C}tea\u{201D}). Leave empty for a plain timer. For cancel or add_time, the timer's name, or \u{201C}all\u{201D} to cancel every one."),
            "hours": ClaudeAPI.number("Hours, for set or add_time"),
            "minutes": ClaudeAPI.number("Minutes, for set or add_time"),
            "seconds": ClaudeAPI.number("Seconds, for set or add_time")
        ], required: ["action"])
    }

    /// Joey's set_timer tool.
    func joey(action: String, label: String, hours: Double?, minutes: Double?, seconds: Double?) -> String {
        guard Self.isOn else {
            return "Timers are switched off (Settings, Joey, \u{201C}Joey can set timers\u{201D}). Say so in one short sentence."
        }
        var total = (hours ?? 0) * 3600 + (minutes ?? 0) * 60 + (seconds ?? 0)
        let now = Date()
        // Remember, forget and list named timers (Services/JoeyTimerPresets.swift).
        if ["remember", "forget", "saved"].contains(action) {
            return JoeyTimerPresets.shared.joey(action: action, label: label, seconds: total)
        }
        // Pause and resume (Services/JoeyTimerPause.swift; off at first).
        if action == "pause" || action == "resume" {
            return JoeyTimerPause.joey(action: action, label: label)
        }
        func line(_ item: Item) -> String {
            if let left = item.paused { return "\(Self.title(item)): paused with \(Self.lengthText(left)) left" }
            return "\(Self.title(item)): \(Self.lengthText(item.ends.timeIntervalSince(now))) left, ends at \(item.ends.formatted(date: .omitted, time: .shortened))"
        }
        switch action {
        case "list":
            guard !items.isEmpty else { return "No timers are running." }
            return "Running timers:\n" + items.map { "- " + line($0) }.joined(separator: "\n")
        case "cancel":
            if label.lowercased().trimmingCharacters(in: .whitespaces) == "all" {
                let count = items.count
                items.removeAll()
                keepTicking()
                return count == 0 ? "No timers were running." : "Cancelled \(count) timer\(count == 1 ? "" : "s")."
            }
            guard let item = find(label) else {
                return items.isEmpty ? "No timers are running." : "Which one? Running: " + items.map { Self.title($0) }.joined(separator: ", ")
            }
            cancel(item)
            return "Cancelled the \(Self.title(item).lowercased())."
        case "add_time":
            guard total >= 1 else { return "How much time should be added?" }
            guard let item = find(label) else {
                return items.isEmpty ? "No timers are running." : "Which one? Running: " + items.map { Self.title($0) }.joined(separator: ", ")
            }
            addTime(item, seconds: total)
            return items.first(where: { $0.id == item.id }).map { "Added \(Self.lengthText(total)). " + line($0) } ?? "Added \(Self.lengthText(total))."
        default:
            // "The usual timer": the saved one usually started around now (end of Services/JoeyTimerPresets.swift; off at first).
            if total < 1, let answer = JoeyTimerPresets.shared.joeyUsual(label: label) { return answer }
            // "Pasta timer" with no length: use the remembered one (Services/JoeyTimerPresets.swift).
            var saved: JoeyTimerPresets.Preset?
            if total < 1, JoeyTimerPresets.isOn, let preset = JoeyTimerPresets.shared.preset(named: label) {
                total = preset.seconds
                saved = preset
            }
            if total < 1, JoeyTimerPresets.isOn, !JoeyTimerPresets.normal(label).isEmpty {
                return "There's no saved length for the \(JoeyTimerPresets.normal(label)) timer yet. Ask how long it should be; it will be remembered after that."
            }
            guard total >= 1, total <= 24 * 3600 else {
                return "A timer can be from 1 second to 24 hours. Ask how long it should be."
            }
            guard let item = add(label: saved?.name ?? label, seconds: total) else {
                return "There are already \(Self.most) timers running; cancel one first."
            }
            let from = saved == nil ? "" : " (the saved length)"
            return "Set\(from). \(line(item)). It shows on the Today screen and rings on this Mac when it's done."
        }
    }
}

// MARK: - Today panel

/// "Timers" on the Today screen, right above Clocks, while a timer is running. With "saved timers
/// as chips" on (Services/JoeyTimerChips.swift; off at first) it also stays up when nothing runs,
/// with one-click chips for the named timers Joey remembers at the bottom.
struct JoeyTimersPanel: View {
    @ObservedObject private var timers = JoeyTimers.shared
    // Watched so the panel appears or goes as soon as the chips' switches or saved list change.
    @ObservedObject private var presets = JoeyTimerPresets.shared
    @AppStorage(JoeyTimerChips.key) private var chipsOn = false
    @AppStorage(JoeyTimerPresets.key) private var presetsOn = false

    var body: some View {
        let chips = chipsOn && presetsOn && !presets.presets.isEmpty
        if !timers.items.isEmpty || chips {
            Panel("Timers") {
                Text(timers.items.isEmpty ? "Saved" : "Set by Joey")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } content: {
                VStack(alignment: .leading, spacing: 8) {
                    if !timers.items.isEmpty {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(timers.items.enumerated()), id: \.element.id) { index, item in
                                    if index > 0 { Divider().opacity(0.5) }
                                    JoeyTimerRow(item: item, now: context.date)
                                }
                            }
                        }
                    }
                    // One-click saved timers (Services/JoeyTimerChips.swift).
                    if chips {
                        if !timers.items.isEmpty { Divider().opacity(0.5) }
                        JoeyTimerChipsRow()
                    }
                }
            }
        }
    }
}

private struct JoeyTimerRow: View {
    var item: JoeyTimers.Item
    var now: Date

    var body: some View {
        let left = JoeyTimers.left(item, now: now)
        let fraction = item.length > 0 ? max(0, min(1, left / item.length)) : 0
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                Circle().stroke(Theme.track, lineWidth: 3)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(Theme.ember, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .opacity(item.paused == nil ? 1 : 0.45)
            }
            .frame(width: 20, height: 20)
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(JoeyTimers.title(item))
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(item.paused == nil ? "Ends at \(item.ends.formatted(date: .omitted, time: .shortened))" : "Paused")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(JoeyTimers.clock(left))
                .font(.stat(22))
                .monospacedDigit()
                .foregroundStyle(item.paused == nil ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
            // Pause and resume (Services/JoeyTimerPause.swift; shown while that's on, or while this one is paused).
            JoeyTimerPauseButton(item: item)
            Button { JoeyTimers.shared.addTime(item, seconds: 60) } label: {
                Image(systemName: "plus.circle")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Add a minute")
            Button { JoeyTimers.shared.cancel(item) } label: {
                Image(systemName: "xmark.circle")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Cancel this timer")
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Add 1 minute") { JoeyTimers.shared.addTime(item, seconds: 60) }
            Button("Add 5 minutes") { JoeyTimers.shared.addTime(item, seconds: 300) }
            JoeyTimerPauseMenuItem(item: item)
            Divider()
            Button("Cancel \(JoeyTimers.title(item))") { JoeyTimers.shared.cancel(item) }
        }
    }
}

// MARK: - Settings

/// The switches, in Settings, Joey, "Controlling the Mac".
struct JoeyTimersSettings: View {
    @AppStorage(JoeyTimers.key) private var isOn = true
    @AppStorage(JoeyTimers.speakKey) private var speaks = true

    var body: some View {
        Toggle("Joey can set timers", isOn: $isOn)
        Text("Say \u{201C}Joey, set a pasta timer for 12 minutes\u{201D}. Running timers show on the Today screen, and when one ends the Mac plays a sound and shows a notification. Timers already running still ring if you switch this off.")
            .font(.callout)
            .foregroundStyle(.secondary)
        if isOn {
            Toggle("Say it out loud when a timer ends (while I'm home)", isOn: $speaks)
            // Buttons on the "is done" notification (Services/JoeyTimerDoneButtons.swift).
            JoeyTimerDoneButtonsSettings()
            // Pause and resume a running timer (Services/JoeyTimerPause.swift; off at first).
            JoeyTimerPauseSettings()
        }
    }
}

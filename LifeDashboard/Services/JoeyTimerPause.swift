import SwiftUI
import AppKit
import UserNotifications

// MARK: - Pause and resume a running timer (14 Dec daily feature)

/// The pasta's on, then the doorbell goes: pause it. Each of Joey's timers (Services/JoeyTimers.swift)
/// can now be paused and carried on later, keeping exactly the time it had left.
///
/// - Today screen, Timers panel: a pause button beside "+1 min" on each timer (play to carry on);
///   a paused timer says "Paused", its ring fades and its time stands still. Also in the right-click menu.
/// - The menu bar panel's Timers block: the same pause and play button.
/// - The menu bar icon's right-click (when "add time to a running timer" is on): "Pause Pasta timer"
///   or "Resume Pasta timer" under the extra minutes, and the heading says "paused".
/// - Joey: "Joey, pause the pasta", "pause the timer", "carry on with the pasta", "resume the tea".
///   Simple ones are answered straight away on the Mac; anything else goes through Joey's set_timer tool.
///
/// A paused timer keeps its time left through a restart or a self-update and never rings until it
/// carries on. "+1 min" on a paused timer adds to the time it keeps. Paused timers still count
/// toward the ten that can run at once.
///
/// Mac-only setting in UserDefaults joey.timers.pause (off at first), in Settings, Joey,
/// "Controlling the Mac", under "Joey can set timers". A timer that's already paused can always be
/// carried on, even after this is switched off. Nothing goes online and Tap In isn't touched.
@MainActor
enum JoeyTimerPause {
    nonisolated static let key = "joey.timers.pause"

    nonisolated static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    // MARK: Pausing from a button or menu

    /// Pauses a running timer, or carries on a paused one. Looked up again first, in case it rang meanwhile.
    static func toggle(_ item: JoeyTimers.Item, hud: Bool = false) {
        guard let now = JoeyTimers.shared.items.first(where: { $0.id == item.id }) else {
            if hud { LauncherHUD.show("\(JoeyTimers.title(item)) has already finished", symbol: "timer") }
            return
        }
        if now.paused == nil {
            guard let paused = JoeyTimers.shared.pause(now) else { return }
            if hud { LauncherHUD.show("\(JoeyTimers.title(paused)) paused \u{00B7} \(JoeyTimers.clock(JoeyTimers.left(paused))) left", symbol: "pause.circle") }
        } else {
            guard let running = JoeyTimers.shared.resume(now) else { return }
            if hud { LauncherHUD.show("\(JoeyTimers.title(running)) carries on \u{00B7} ends at \(running.ends.formatted(date: .omitted, time: .shortened))", symbol: "play.circle") }
        }
    }

    // MARK: Joey

    /// The extra set_timer actions while this is on.
    nonisolated static var toolActions: [String] { isOn ? ["pause", "resume"] : [] }

    /// The extra line for set_timer's description while this is on.
    nonisolated static func toolHint() -> String {
        guard isOn else { return "" }
        return " Timers can be paused: \u{201C}pause the pasta\u{201D} is pause, \u{201C}carry on with the pasta\u{201D} or \u{201C}resume the timer\u{201D} is resume (label = the timer's name; leave it empty when only one fits). A paused timer keeps its time left and doesn't ring until it's resumed; list shows which are paused."
    }

    /// What a name points at for pausing (wanting a running one) or resuming (wanting a paused one).
    /// Returns the timer to change, or one with that name that's already in the other state.
    private static func pick(_ label: String, wantPaused: Bool) -> (item: JoeyTimers.Item?, already: JoeyTimers.Item?) {
        let timers = JoeyTimers.shared
        let pool = timers.items.filter { ($0.paused != nil) == wantPaused }
        let wanted = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " timer", with: "")
        if wanted.isEmpty || wanted == "timer" || wanted == "timers" {
            if pool.count == 1 { return (pool.first, nil) }
            if pool.isEmpty, timers.items.count == 1 { return (nil, timers.items.first) }
            return (nil, nil)
        }
        let named = timers.items.filter { item in
            let name = item.label.lowercased()
            return !name.isEmpty && (name.contains(wanted) || wanted.contains(name))
        }
        if let match = named.first(where: { ($0.paused != nil) == wantPaused }) { return (match, nil) }
        return (nil, named.first)
    }

    /// Joey's pause and resume actions on set_timer.
    static func joey(action: String, label: String) -> String {
        guard isOn else {
            return "Pausing timers is switched off (Settings, Joey, under \u{201C}Joey can set timers\u{201D}). Say so in one short sentence."
        }
        let timers = JoeyTimers.shared
        guard !timers.items.isEmpty else { return "No timers are running." }
        let pausing = action == "pause"
        let found = pick(label, wantPaused: !pausing)
        if let item = found.item {
            return pausing ? pausedLine(item) : resumedLine(item)
        }
        if let already = found.already {
            return pausing
                ? "The \(JoeyTimers.title(already).lowercased()) is already paused with \(JoeyTimers.lengthText(JoeyTimers.left(already))) left."
                : "The \(JoeyTimers.title(already).lowercased()) isn't paused; it ends at \(already.ends.formatted(date: .omitted, time: .shortened))."
        }
        let pool = timers.items.filter { ($0.paused != nil) == !pausing }
        if pool.isEmpty { return pausing ? "Every timer is already paused." : "No timer is paused." }
        return "Which one? " + (pausing ? "Running: " : "Paused: ") + pool.map { JoeyTimers.title($0) }.joined(separator: ", ")
    }

    private static func pausedLine(_ item: JoeyTimers.Item) -> String {
        guard let paused = JoeyTimers.shared.pause(item) else { return "The \(JoeyTimers.title(item).lowercased()) has already finished." }
        let name = paused.label.isEmpty ? "the timer" : "the \(paused.label.lowercased())"
        return "Paused the \(JoeyTimers.title(paused).lowercased()) with \(JoeyTimers.lengthText(JoeyTimers.left(paused))) left. Say \u{201C}carry on with \(name)\u{201D} when you're ready."
    }

    private static func resumedLine(_ item: JoeyTimers.Item) -> String {
        guard let running = JoeyTimers.shared.resume(item) else { return "The \(JoeyTimers.title(item).lowercased()) has already finished." }
        return "The \(JoeyTimers.title(running).lowercased()) carries on: \(JoeyTimers.lengthText(JoeyTimers.left(running))) left, ends at \(running.ends.formatted(date: .omitted, time: .shortened))."
    }

    // MARK: Answered straight away (from Services/JoeyQuickMore.swift)

    /// "pause the pasta", "pause the timer", "resume the tea", "carry on with the pasta", already
    /// cleaned up by JoeyQuick (lower case, no "Joey"). Returns nil for anything that isn't clearly
    /// one of Joey's timers ("pause the music" goes on as before).
    static func instant(_ text: String) -> String? {
        guard isOn, JoeyTimers.isOn, !JoeyTimers.shared.items.isEmpty else { return nil }
        let pausePattern = #"^(?:pause|hold|freeze) (?:the |my )?(.+)$"#
        let resumePattern = #"^(?:resume|unpause|un pause|continue|carry on with|keep going with) (?:the |my )?(.+)$"#
        let pausing: Bool
        var name: String
        if text.range(of: pausePattern, options: .regularExpression) != nil {
            pausing = true
            name = text.replacingOccurrences(of: pausePattern, with: "$1", options: .regularExpression)
        } else if text.range(of: resumePattern, options: .regularExpression) != nil {
            pausing = false
            name = text.replacingOccurrences(of: resumePattern, with: "$1", options: .regularExpression)
        } else {
            return nil
        }
        if name.hasSuffix(" timer") { name = String(name.dropLast(6)) }
        let general = ["timer", "timers"].contains(name)
        // Only a name that matches a timer, or "the timer"; anything else is left to Joey.
        let found = pick(general ? "" : name, wantPaused: !pausing)
        guard found.item != nil || found.already != nil || general else { return nil }
        return joey(action: pausing ? "pause" : "resume", label: general ? "" : name)
    }
}

// MARK: - Buttons

/// Pause or play beside "+1 min" (Today's Timers panel and the menu bar panel). Shown while pausing
/// is on, and always on a timer that's paused, so it can be carried on.
struct JoeyTimerPauseButton: View {
    var item: JoeyTimers.Item
    @AppStorage(JoeyTimerPause.key) private var isOn = false

    var body: some View {
        if isOn || item.paused != nil {
            Button { JoeyTimerPause.toggle(item) } label: {
                Image(systemName: item.paused == nil ? "pause.circle" : "play.circle.fill")
            }
            .buttonStyle(.plain)
            .foregroundStyle(item.paused == nil ? Color.secondary : Theme.ember)
            .help(item.paused == nil ? "Pause \(JoeyTimers.title(item)), keeping the time left" : "Carry on with \(JoeyTimers.title(item))")
        }
    }
}

/// "Pause" or "Resume" in a timer's right-click menu.
struct JoeyTimerPauseMenuItem: View {
    var item: JoeyTimers.Item
    @AppStorage(JoeyTimerPause.key) private var isOn = false

    var body: some View {
        if isOn || item.paused != nil {
            Button(item.paused == nil ? "Pause" : "Resume") { JoeyTimerPause.toggle(item) }
        }
    }
}

// MARK: - "Still paused" nudge (18 Dec, from the ideas list)

/// A gentle Mac notification when a timer has sat paused for half an hour: "Pasta is still paused
/// with 6 min left", with Resume and Cancel. Once per pause. Never while Tap In is Away (it waits
/// until you're back). Mac-only setting joey.timers.pausedNudge (off at first), under the pause switch.
let joeyTimerPausedCategory = "joey.timer.paused"
let joeyTimerPausedResume = "joey.timer.paused.resume"
let joeyTimerPausedCancel = "joey.timer.paused.cancel"

extension JoeyTimerPause {
    nonisolated static let nudgeKey = "joey.timers.pausedNudge"
    /// How long a timer sits paused before the nudge.
    static let nudgeAfter: TimeInterval = 30 * 60

    static var nudges: Bool { UserDefaults.standard.bool(forKey: nudgeKey) }

    static func needsNudge(_ item: JoeyTimers.Item, now: Date) -> Bool {
        guard nudges, item.paused != nil, item.nudged != true, let at = item.pausedAt,
              now.timeIntervalSince(at) >= nudgeAfter else { return false }
        return TapIn.shared.state != .away
    }

    static func nudge(_ item: JoeyTimers.Item) {
        let title = JoeyTimers.title(item)
        let left = JoeyTimers.clock(JoeyTimers.left(item))
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let resume = UNNotificationAction(identifier: joeyTimerPausedResume, title: "Resume", options: [])
            let cancel = UNNotificationAction(identifier: joeyTimerPausedCancel, title: "Cancel timer", options: [.destructive])
            var all = await center.notificationCategories().filter { $0.identifier != joeyTimerPausedCategory }
            all.insert(UNNotificationCategory(identifier: joeyTimerPausedCategory, actions: [resume, cancel], intentIdentifiers: [], options: []))
            center.setNotificationCategories(all)
            let content = UNMutableNotificationContent()
            content.title = "\(title) is still paused"
            content.body = "\(left) left. Carry on, or cancel it?"
            content.categoryIdentifier = joeyTimerPausedCategory
            content.userInfo = ["id": item.id.uuidString]
            try? await center.add(UNNotificationRequest(identifier: "joey.timer.paused.\(item.id.uuidString)", content: content, trigger: nil))
        }
    }

    /// Resume or Cancel on the nudge (routed from Views/HabitNudge.swift). A click on it opens Today.
    static func handleNudge(action: String, id: String) {
        let item = JoeyTimers.shared.items.first { $0.id.uuidString == id }
        switch action {
        case joeyTimerPausedResume:
            if let item, item.paused != nil { toggle(item, hud: true) }
        case joeyTimerPausedCancel:
            if let item { JoeyTimers.shared.cancel(item) }
        case UNNotificationDefaultActionIdentifier:
            Router.shared.pane = .today
            TapIn.openMainWindow()
        default:
            break
        }
    }
}

// MARK: - Settings

/// In Settings, Joey, "Controlling the Mac", under "Joey can set timers".
struct JoeyTimerPauseSettings: View {
    @AppStorage(JoeyTimerPause.key) private var isOn = false
    @AppStorage(JoeyTimerPause.nudgeKey) private var nudge = false

    var body: some View {
        Toggle("Pause and resume a running timer (\u{201C}Joey, pause the pasta\u{201D})", isOn: $isOn)
            .help("A paused timer keeps its time left, even through a restart, and doesn't ring until it carries on.")
        if isOn {
            Text("A pause button on each timer on the Today screen and in the menu bar panel, \u{201C}Pause\u{201D} in the menu bar icon's right-click (when adding time from there is on), or say \u{201C}pause the pasta\u{201D} and \u{201C}carry on with the pasta\u{201D}.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Toggle("Remind me if a timer stays paused for half an hour", isOn: $nudge)
                .help("A Mac notification, \u{201C}Pasta is still paused \u{00B7} 6:00 left\u{201D}, with Resume and Cancel. Once per pause, never while you're away.")
        }
    }
}

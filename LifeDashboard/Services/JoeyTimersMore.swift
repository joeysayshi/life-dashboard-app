import SwiftUI
import AppKit

// MARK: - Joey's timers in more places (overnight, 12–13 Dec)

/// The two follow-ups to Joey's kitchen timers (Services/JoeyTimers.swift) from the idea list:
///
/// 1. Full-screen Joey: a small chip per running timer under the standby clock, with the name and
///    the time left, so the bedside-style clock also shows the pasta. Switch joey.timers.standby (on).
/// 2. The menu bar panel and ⌘K: a "Timers" block in the panel with the time left, +1 min and
///    cancel (switch joey.timers.menuBar, off at first, in Settings, General, "Menu bar panel"), and
///    in the ⌘K box "timer 10", "timer pasta 12" or "tea timer 4 min" starts one without asking Joey,
///    while each running timer shows as a row with "Add 1 Minute" and "Cancel" (switch
///    joey.timers.palette, off at first, in Settings, Joey, next to "Joey can set timers").
///
/// Nothing goes online and nothing here touches Tap In.
@MainActor
enum JoeyTimersMore {
    nonisolated static let standbyKey = "joey.timers.standby"
    nonisolated static let menuBarKey = "joey.timers.menuBar"
    nonisolated static let paletteKey = "joey.timers.palette"

    static var onStandby: Bool { UserDefaults.standard.object(forKey: standbyKey) as? Bool ?? true }
    static var inMenuBar: Bool { UserDefaults.standard.bool(forKey: menuBarKey) }
    static var inPalette: Bool { UserDefaults.standard.bool(forKey: paletteKey) }

    // MARK: Reading "timer 10" in the search box

    /// What the box understood: a length in seconds and an optional name.
    struct Parsed: Equatable {
        var label: String
        var seconds: TimeInterval
    }

    /// "timer 10" (minutes), "timer 90s", "timer 1h 30", "timer 5:30", "pasta timer 12",
    /// "timer tea 4 min", "10 min timer". Needs the word "timer" and one length.
    nonisolated static func parse(_ text: String) -> Parsed? {
        let words = text.lowercased()
            .replacingOccurrences(of: ",", with: " ")
            .split(separator: " ").map(String.init)
        guard words.contains("timer") || words.contains("timers") else { return nil }
        var seconds: TimeInterval = 0
        var found = false
        var label: [String] = []
        var index = 0
        let units: [String: TimeInterval] = [
            "s": 1, "sec": 1, "secs": 1, "second": 1, "seconds": 1,
            "m": 60, "min": 60, "mins": 60, "minute": 60, "minutes": 60,
            "h": 3600, "hr": 3600, "hrs": 3600, "hour": 3600, "hours": 3600
        ]
        let fillers: Set<String> = ["timer", "timers", "a", "for", "set", "start", "of", "and"]
        while index < words.count {
            let word = words[index]
            // "5:30" = 5 minutes 30 seconds.
            if word.contains(":") {
                let parts = word.split(separator: ":").compactMap { Double($0) }
                if parts.count == 2 { seconds += parts[0] * 60 + parts[1]; found = true; index += 1; continue }
                if parts.count == 3 { seconds += parts[0] * 3600 + parts[1] * 60 + parts[2]; found = true; index += 1; continue }
            }
            // "10", "10m", "1h", "90s", "1.5h".
            let digits = word.prefix { $0.isNumber || $0 == "." }
            if !digits.isEmpty, let value = Double(digits) {
                let rest = String(word.dropFirst(digits.count))
                if rest.isEmpty {
                    // A unit as the next word, else minutes.
                    if index + 1 < words.count, let unit = units[words[index + 1]] {
                        seconds += value * unit
                        index += 2
                    } else {
                        seconds += value * 60
                        index += 1
                    }
                    found = true
                    continue
                }
                if let unit = units[rest] {
                    seconds += value * unit
                    found = true
                    index += 1
                    continue
                }
            }
            if !fillers.contains(word), units[word] == nil { label.append(word) }
            index += 1
        }
        guard found, seconds >= 1, seconds <= 24 * 3600 else { return nil }
        return Parsed(label: label.joined(separator: " "), seconds: seconds)
    }

    // MARK: ⌘K

    /// "Start a 10 min Timer" when the words read as one (only while the switch is on).
    static func instantRows(_ text: String) -> [PaletteCommand] {
        guard inPalette, JoeyTimers.isOn else { return [] }
        // No length typed: "timer pasta" starts a saved one (Services/JoeyTimerPresets.swift; off at first).
        guard let parsed = parse(text) else { return JoeyTimerPresets.shared.paletteRows(text) }
        let item = JoeyTimers.Item(label: parsed.label, ends: Date().addingTimeInterval(parsed.seconds), length: parsed.seconds)
        let name = JoeyTimers.title(item)
        return [PaletteCommand(id: "joey.timer.start", title: "Start \(name): \(JoeyTimers.lengthText(parsed.seconds))",
                               subtitle: "Ends at \(item.ends.formatted(date: .omitted, time: .shortened)). Rings on this Mac, like Joey's timers",
                               symbol: "timer", group: "Timers", accessory: "Timer", verb: "Start", remember: false) {
            if JoeyTimers.shared.add(label: parsed.label, seconds: parsed.seconds) != nil {
                LauncherHUD.show("\(name) · \(JoeyTimers.lengthText(parsed.seconds))", symbol: "timer")
            } else {
                LauncherHUD.show("\(JoeyTimers.most) timers are already running", symbol: "exclamationmark.triangle")
            }
        }]
    }

    /// One row per running timer, with +1 min and cancel (only while the switch is on).
    static func paletteCommands() -> [PaletteCommand] {
        guard inPalette else { return [] }
        let now = Date()
        return JoeyTimers.shared.items.map { item in
            let name = JoeyTimers.title(item)
            // A paused timer shows its kept time and "Paused", with Resume among its actions (Services/JoeyTimerPause.swift).
            var actions: [PaletteAction] = []
            if JoeyTimerPause.isOn || item.paused != nil {
                actions.append(PaletteAction(title: item.paused == nil ? "Pause \(name)" : "Resume \(name)",
                                             symbol: item.paused == nil ? "pause.circle" : "play.circle") {
                    JoeyTimerPause.toggle(item, hud: true)
                })
            }
            return PaletteCommand(id: "joey.timer.\(item.id.uuidString)", title: "\(name): \(JoeyTimers.clock(JoeyTimers.left(item, now: now))) left",
                                  subtitle: item.paused == nil ? "Ends at \(item.ends.formatted(date: .omitted, time: .shortened))" : "Paused",
                                  symbol: "timer", group: "Timers", keywords: "timer timers time left kitchen countdown \(item.label)",
                                  accessory: "Timer", verb: "Add 1 Minute",
                                  actions: actions + [
                                    PaletteAction(title: "Add 5 Minutes", symbol: "goforward.5") { JoeyTimers.shared.addTime(item, seconds: 300) },
                                    PaletteAction(title: "Cancel \(name)", symbol: "xmark.circle") { JoeyTimers.shared.cancel(item) }
                                  ], remember: false) {
                JoeyTimers.shared.addTime(item, seconds: 60)
                LauncherHUD.show("\(name) +1 min", symbol: "plus.circle")
            }
        }
    }
}

// MARK: - Full-screen Joey standby

/// Under the standby clock: one quiet chip per running timer.
struct JoeyTimersStandbyChips: View {
    @ObservedObject private var timers = JoeyTimers.shared
    @AppStorage(JoeyTimersMore.standbyKey) private var isOn = true
    var now: Date

    var body: some View {
        if isOn, !timers.items.isEmpty {
            HStack(spacing: 10) {
                ForEach(timers.items.prefix(4)) { item in
                    HStack(spacing: 6) {
                        Image(systemName: "timer")
                        Text(JoeyTimers.title(item).uppercased())
                            .font(JarvisStyle.label(11))
                            .tracking(2)
                        Text(JoeyTimers.clock(JoeyTimers.left(item, now: now)))
                            .font(.system(size: 15, weight: .light, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(JarvisStyle.text)
                    }
                    .foregroundStyle(JarvisStyle.cyan.opacity(0.85))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(JarvisStyle.cyan.opacity(0.08)))
                    .overlay(Capsule().strokeBorder(JarvisStyle.cyan.opacity(0.35), lineWidth: 1))
                }
                if timers.items.count > 4 {
                    Text("+\(timers.items.count - 4)")
                        .font(JarvisStyle.label(11))
                        .foregroundStyle(JarvisStyle.dim)
                }
            }
            .help("Joey's timers")
        }
    }
}

// MARK: - Menu bar panel

/// "Timers" in the menu bar panel while one runs (off at first).
struct JoeyTimersMenuBarRow: View {
    @ObservedObject private var timers = JoeyTimers.shared
    @AppStorage(JoeyTimersMore.menuBarKey) private var isOn = false

    var body: some View {
        if isOn, !timers.items.isEmpty {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(alignment: .leading, spacing: 6) {
                    Text("Timers")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    ForEach(timers.items) { item in
                        HStack(spacing: 8) {
                            Image(systemName: "timer")
                                .foregroundStyle(Theme.ember)
                            Text(JoeyTimers.title(item))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(JoeyTimers.clock(JoeyTimers.left(item, now: context.date)))
                                .font(.stat(14))
                                .monospacedDigit()
                                .foregroundStyle(item.paused == nil ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                            // Pause and resume (Services/JoeyTimerPause.swift).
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
                            .help("Cancel \(JoeyTimers.title(item))")
                        }
                    }
                }
            }
        }
    }
}

/// The menu bar switch, in Settings, General, "Menu bar panel".
struct JoeyTimersMenuBarSettings: View {
    @AppStorage(JoeyTimersMore.menuBarKey) private var isOn = false

    var body: some View {
        Toggle("Show Joey's running timers, with +1 min and cancel", isOn: $isOn)
    }
}

/// The standby and ⌘K switches, under "Joey can set timers".
struct JoeyTimersMoreSettings: View {
    @AppStorage(JoeyTimersMore.standbyKey) private var standby = true
    @AppStorage(JoeyTimersMore.paletteKey) private var palette = false

    var body: some View {
        Toggle("Show running timers under full-screen Joey's standby clock", isOn: $standby)
        Toggle("Timers in the search box (\u{201C}timer 10\u{201D} starts one without asking Joey)", isOn: $palette)
    }
}

import SwiftUI

/// Joey can use the Toolbox (Views/ToolboxView.swift): "start a tabata", "metronome at 90",
/// "play brown noise for 30 minutes", "set an alarm for 6:30 on weekdays", "how many days until
/// Christmas on my countdowns?", "open the unit converter", "new sticky note saying …".
/// One tool, toolbox, offered while UserDefaults joey.toolbox is on (default on; Settings, Joey,
/// "Controlling the Mac"). Everything stays on this Mac.
@MainActor
enum JoeyToolbox {
    nonisolated static let key = "joey.toolbox"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static func toolDefinitions() -> [[String: Any]] {
        guard isOn else { return [] }
        typealias C = ClaudeAPI
        return [
            C.tool("toolbox", "The Toolbox screen's tools on this Mac. Actions: interval (start an interval timer: work seconds, rest seconds, rounds; or stop), metronome (bpm, or stop), noise (colour white/pink/brown, minutes for a sleep timer, or stop), alarm_set (hour 0-23, minute, label, days: once/weekdays/weekends/every_day), alarm_list, alarm_cancel (label or time), countdown_add (title, date as YYYY-MM-DD), countdown_list, sticky (text: a sticky note floating on screen), open (tool: one of \(ToolboxTool.allCases.map(\.rawValue).joined(separator: ", "))), big_clock. Alarms only ring while the user is tapped in.", [
                "action": C.choice("What to do", ["interval", "metronome", "noise", "alarm_set", "alarm_list", "alarm_cancel", "countdown_add", "countdown_list", "sticky", "open", "big_clock", "stop"]),
                "work": C.integer("interval: work seconds"),
                "rest": C.integer("interval: rest seconds"),
                "rounds": C.integer("interval: rounds"),
                "bpm": C.integer("metronome: beats a minute, 30-250"),
                "colour": C.choice("noise colour", ["white", "pink", "brown"]),
                "minutes": C.integer("noise: stop after this many minutes"),
                "hour": C.integer("alarm hour 0-23"),
                "minute": C.integer("alarm minute"),
                "days": C.choice("alarm repeat", ["once", "weekdays", "weekends", "every_day"]),
                "label": C.string("alarm label, or which alarm to cancel"),
                "title": C.string("countdown title"),
                "date": C.string("countdown date, YYYY-MM-DD"),
                "text": C.string("sticky note text"),
                "tool": C.string("open: the tool's name"),
                "stop": C.boolean("true to stop the interval timer, metronome or noise")
            ], required: ["action"])
        ]
    }

    static func handle(_ name: String, _ input: [String: Any]) -> String? {
        guard name == "toolbox" else { return nil }
        guard isOn else { return "Joey's Toolbox control is switched off (Settings, Joey)." }
        func s(_ k: String) -> String { (input[k] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func i(_ k: String) -> Int? { (input[k] as? NSNumber)?.intValue }
        let stop = (input["stop"] as? Bool) == true

        switch s("action") {
        case "interval":
            let t = IntervalTimer.shared
            if stop { t.stop(); return "Stopped the interval timer." }
            t.use(.init(name: "Joey", work: max(5, i("work") ?? t.work), rest: max(0, i("rest") ?? t.rest), rounds: max(1, i("rounds") ?? t.rounds)))
            t.start()
            ToolboxFloat.show(.interval)
            return "Started intervals: \(t.work)s work, \(t.rest)s rest, \(t.rounds) rounds (5 s to get ready). It's floating on screen."
        case "metronome":
            if stop { Metronome.shared.stop(); return "Metronome stopped." }
            let bpm = min(250, max(30, i("bpm") ?? Metronome.shared.bpm))
            Metronome.shared.bpm = bpm
            Metronome.shared.play()
            return "Metronome playing at \(bpm)."
        case "noise":
            let n = NoisePlayer.shared
            if stop { n.stop(); return "Noise stopped." }
            if let c = NoiseEngine.Colour.allCases.first(where: { $0.rawValue.lowercased() == s("colour") }) { n.colour = c }
            if let m = i("minutes"), m > 0 { n.sleepTimer(minutes: min(m, 600)) } else { n.play() }
            return "\(n.colour.rawValue) noise playing" + (i("minutes").map { " for \($0) minutes, fading out at the end." } ?? ". Say stop when you want it off.")
        case "stop":
            IntervalTimer.shared.stop(); Metronome.shared.stop(); NoisePlayer.shared.stop()
            return "Stopped the interval timer, metronome and noise."
        case "alarm_set":
            guard let h = i("hour"), (0...23).contains(h) else { return "Which hour (0-23)?" }
            let m = min(59, max(0, i("minute") ?? 0))
            let days: [Int] = ["weekdays": [2, 3, 4, 5, 6], "weekends": [1, 7], "every_day": Array(1...7)][s("days")] ?? []
            AlarmClock.shared.add(hour: h, minute: m, label: s("label"), days: days)
            let a = AlarmClock.Alarm(hour: h, minute: m, label: "", days: days)
            return "Alarm set for \(AlarmClock.timeText(a)) (\(AlarmClock.daysText(days))). It rings while the user is tapped in."
        case "alarm_list":
            let list = AlarmClock.shared.alarms
            if list.isEmpty { return "No alarms set." }
            return list.map { "\(AlarmClock.timeText($0)) \(AlarmClock.daysText($0.days))\($0.label.isEmpty ? "" : " \($0.label)")\($0.isOn ? "" : " (off)")" }.joined(separator: "\n")
        case "alarm_cancel":
            let key = s("label").lowercased()
            let before = AlarmClock.shared.alarms.count
            AlarmClock.shared.alarms.removeAll { !key.isEmpty && ($0.label.lowercased().contains(key) || AlarmClock.timeText($0).lowercased().contains(key)) }
            let gone = before - AlarmClock.shared.alarms.count
            return gone == 0 ? "No alarm matched \u{201C}\(key)\u{201D}." : "Removed \(gone) alarm\(gone == 1 ? "" : "s")."
        case "countdown_add":
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
            guard let d = f.date(from: s("date")) else { return "I need the date as YYYY-MM-DD." }
            let title = s("title").isEmpty ? "Countdown" : s("title")
            Countdowns.shared.items.append(.init(title: title, date: d))
            return "Added \(title): \(Countdowns.days(until: d)) days to go."
        case "countdown_list":
            let list = Countdowns.shared.items.filter { Countdowns.days(until: $0.date) >= 0 }.sorted { $0.date < $1.date }
            return list.isEmpty ? "No countdowns yet." : list.map { "\($0.title): \(Countdowns.phrase($0)) (\($0.date.formatted(date: .abbreviated, time: .omitted)))" }.joined(separator: "\n")
        case "sticky":
            StickyNotes.shared.new()
            if let last = StickyNotes.shared.notes.indices.last { StickyNotes.shared.notes[last].text = s("text") }
            return "Put a sticky note on the screen."
        case "open":
            let want = s("tool").lowercased()
            guard let tool = ToolboxTool.allCases.first(where: { $0.rawValue.lowercased() == want || $0.title.lowercased().contains(want) || $0.keywords.contains(want) }) else {
                return "There's no tool called \(want)."
            }
            ToolboxStore.open(tool)
            return "Opened \(tool.title)."
        case "big_clock":
            BigClockScreen.show()
            return "The big clock fills the screen; Esc closes it."
        default:
            return "Unknown toolbox action."
        }
    }
}

/// Settings, Joey, "Controlling the Mac".
struct JoeyToolboxSettings: View {
    @AppStorage(JoeyToolbox.key) private var isOn = true
    var body: some View {
        Toggle("Joey can use the Toolbox: intervals, metronome, noise, alarms, countdowns, sticky notes", isOn: $isOn)
    }
}

// MARK: - Today panel

/// On the Today screen (switch today.toolbox, off): the next countdowns, the next alarm and
/// buttons for starred Toolbox tools.
struct TodayToolboxPanel: View {
    static let key = "today.toolbox"
    @ObservedObject private var countdowns = Countdowns.shared
    @ObservedObject private var alarms = AlarmClock.shared
    @ObservedObject private var store = ToolboxStore.shared

    var body: some View {
        Panel("Toolbox") {
            VStack(alignment: .leading, spacing: 10) {
                let next = countdowns.items.filter { Countdowns.days(until: $0.date) >= 0 }.sorted { $0.date < $1.date }.prefix(3)
                if !next.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(Array(next)) { c in
                            VStack(alignment: .leading, spacing: 2) {
                                Label(c.title, systemImage: c.symbol).font(.callout).lineLimit(1)
                                Text(Countdowns.phrase(c)).font(.title3.weight(.semibold)).monospacedDigit()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                if let (a, at) = alarms.next() {
                    Label("Alarm \(AlarmClock.timeText(a)) · in \(at.timeIntervalSinceNow.formattedDuration)", systemImage: "alarm.fill")
                        .font(.callout).foregroundStyle(.secondary)
                }
                FlowRow(spacing: 6) {
                    ForEach(store.favourites) { t in
                        Button { ToolboxStore.open(t) } label: { Label(t.title, systemImage: t.symbol) }.controlSize(.small)
                    }
                }
            }
        }
    }
}

struct TodayToolboxSettings: View {
    @AppStorage(TodayToolboxPanel.key) private var isOn = false
    var body: some View {
        Toggle("Toolbox: your next countdowns, the next alarm and your starred tools", isOn: $isOn)
    }
}

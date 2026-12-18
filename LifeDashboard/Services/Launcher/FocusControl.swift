import SwiftUI

/// Stop, pause, resume or stretch the running focus block in everyday words, in the ⌘K box and with Joey.
/// "stop focusing", "end the focus block", "pause focus", "resume focus", "add 15 minutes",
/// "15 more minutes", "another half an hour", "extend focus by 10", "+15". The rows only show while
/// a block (or a break) is on, at the top of the results.
///
/// Stopping keeps the minutes done so far (like the Focus screen's Finish button); ⌘K on that row
/// offers "Stop without keeping the minutes". Adding time stretches the block itself, so it logs its
/// full new length when it ends (never past four hours in all, FocusTimer.extend). Pause, resume
/// and stop words need a focus word with them ("pause focus", not just "pause"), so they never get
/// in the way of music or other rows; adding time needs "add", "more", "extra", "another" or "+".
/// Spoken lengths ("half an hour", "an hour") are read with FocusQuickStart.spokenLengths.
///
/// Switches: Settings, Search, "Focus from the search box": "Stop, pause and add time by typing"
/// (UserDefaults launcher.focusControl, on) and "Joey can add time to a block"
/// (UserDefaults assistant.focusControl, on; Joey's focus_timer add_time and resume).
/// Nothing new is saved or sent.
@MainActor
enum FocusControl {
    static let key = "launcher.focusControl"
    static let joeyKey = "assistant.focusControl"

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    static var joeyOn: Bool {
        UserDefaults.standard.object(forKey: joeyKey) as? Bool ?? true
    }

    /// Minutes added when no length is given ("add more time to focus").
    static let usualExtra = 15

    enum Command: Equatable {
        case stop, pause, resume, add(Int)
    }

    // MARK: Reading what was typed

    private static let focusWords: Set<String> = ["focus", "focusing", "focussing", "timer", "block", "session", "pomodoro"]
    private static let stopWords: Set<String> = ["stop", "end", "finish", "done", "quit", "wrap", "cancel"]
    private static let pauseWords: Set<String> = ["pause", "hold"]
    private static let resumeWords: Set<String> = ["resume", "continue", "unpause", "keep", "carry"]
    private static let addWords: Set<String> = ["add", "extend", "more", "extra", "another", "longer", "stretch"]
    /// Little words that may sit around the command without changing it.
    private static let filler: Set<String> = [
        "the", "my", "a", "an", "this", "to", "on", "by", "for", "it", "please", "now", "of", "me", "i", "im",
        "i'm", "current", "time", "minutes", "minute", "min", "mins", "and", "just", "give", "can", "you",
        "with", "up", "going", "early", "let's", "lets", "ok", "okay", "hey", "joey", "go", "back", "again", "here"
    ]

    static func parse(_ query: String) -> Command? {
        var words = query.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .split(separator: " ")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:")) }
            .filter { !$0.isEmpty }
        guard !words.isEmpty, words.count <= 10 else { return nil }

        // "+15", "+1h"
        if words.count == 1, words[0].hasPrefix("+"), words[0].count > 1 {
            let rest = String(words[0].dropFirst())
            guard let minutes = Int(rest) ?? FocusQuickStart.withUnit(rest) else { return nil }
            return .add(clamp(minutes))
        }

        let saidAnother = words.contains("another")
        // "another hour" reads like "an hour"; "another 10 minutes" like "10 minutes".
        words = words.map { $0 == "another" ? "an" : $0 }
        let tokens = FocusQuickStart.spokenLengths(words)

        var minutes: Int?
        var rest: [String] = []
        var i = 0
        while i < tokens.count {
            let low = tokens[i].lowercased()
            let next = i + 1 < tokens.count ? tokens[i + 1].lowercased() : nil
            if minutes == nil, let number = Double(low), number > 0 {
                var value = number
                if let next, ["h", "hr", "hrs", "hour", "hours"].contains(next) {
                    value *= 60
                    i += 1
                }
                minutes = Int(value.rounded())
                i += 1
                continue
            }
            if minutes == nil, let found = FocusQuickStart.withUnit(low) {
                minutes = found
                i += 1
                continue
            }
            rest.append(low)
            i += 1
        }

        let known = filler.union(focusWords).union(stopWords).union(pauseWords).union(resumeWords).union(addWords)
        guard rest.allSatisfy({ known.contains($0) }) else { return nil }
        let has: (Set<String>) -> Bool = { set in rest.contains { set.contains($0) } }
        let focusSaid = has(focusWords)

        if has(addWords) || saidAnother {
            guard minutes != nil || focusSaid || rest.contains("time") else { return nil }
            guard !has(stopWords), !has(pauseWords) else { return nil }
            return .add(clamp(minutes ?? usualExtra))
        }
        // Stop, pause and resume never take a length ("stop in 10 minutes" isn't understood).
        guard minutes == nil, focusSaid else { return nil }
        if has(pauseWords) { return .pause }
        if has(stopWords) { return .stop }
        if has(resumeWords) { return .resume }
        return nil
    }

    private static func clamp(_ minutes: Int) -> Int {
        max(1, min(120, minutes))
    }

    // MARK: Rows for the search box

    static func instantRows(_ query: String) -> [PaletteCommand] {
        let timer = FocusTimer.shared
        guard isOn, timer.isActive, let command = parse(query) else { return [] }
        if timer.phase == .rest { return breakRows(command) }

        let what = timer.label.isEmpty ? "" : "\u{201C}\(timer.label)\u{201D}, "
        let openFocus = PaletteAction(title: "Open the Focus screen", symbol: "timer") {
            Router.shared.pane = .focus
        }

        switch command {
        case .stop:
            let done = timer.elapsedMinutes
            let title = done >= 1 ? "Stop focusing and keep \(FocusQuickStart.lengthText(done))" : "Stop focusing (under a minute, nothing to keep)"
            return [PaletteCommand(id: "focus.control.stop", title: title,
                                   subtitle: "\(what)\(timer.timeText) left  ·  ⌘K to stop without keeping it",
                                   symbol: "stop.circle", group: "Focus", accessory: "Focus", verb: "Stop",
                                   actions: [
                                       PaletteAction(title: "Stop without keeping the minutes", symbol: "trash") {
                                           timer.discard()
                                           LauncherHUD.show("Focus stopped, nothing kept", symbol: "stop.circle")
                                       },
                                       openFocus
                                   ], remember: false) {
                stop()
            }]

        case .pause, .resume:
            if timer.status == .running {
                return [PaletteCommand(id: "focus.control.pause", title: "Pause focus",
                                       subtitle: "\(what)\(timer.timeText) left. Resume the same way",
                                       symbol: "pause.circle", group: "Focus", accessory: "Focus", verb: "Pause",
                                       actions: [openFocus], remember: false) {
                    timer.pause()
                    LauncherHUD.show("Focus paused, \(timer.timeText) left", symbol: "pause.circle")
                }]
            }
            return [PaletteCommand(id: "focus.control.resume", title: "Resume focus",
                                   subtitle: "\(what)\(timer.timeText) left",
                                   symbol: "play.circle", group: "Focus", accessory: "Focus", verb: "Resume",
                                   actions: [openFocus], remember: false) {
                timer.start()
                LauncherHUD.show("Focusing again, \(timer.timeText) left", symbol: "play.circle")
            }]

        case .add(let minutes):
            let room = Int(((FocusTimer.longestBlock - timer.total) / 60).rounded(.down))
            guard room >= 1 else {
                return [PaletteCommand(id: "focus.control.add", title: "This block is already 4 hours long",
                                       subtitle: "Blocks can't be stretched past 4 hours. Start another when it ends",
                                       symbol: "clock.badge.exclamationmark", group: "Focus", accessory: "Focus",
                                       verb: "Open Focus", remember: false) {
                    Router.shared.pane = .focus
                }]
            }
            let adding = min(minutes, room)
            var others: [PaletteAction] = [5, 10, 15, 30, 60].filter { $0 != adding && $0 <= room }.map { other in
                PaletteAction(title: "Add \(FocusQuickStart.lengthText(other)) instead", symbol: "plus.circle") {
                    add(other)
                }
            }
            others.append(openFocus)
            return [PaletteCommand(id: "focus.control.add", title: "Add \(FocusQuickStart.lengthText(adding)) to focus",
                                   subtitle: "\(what)\(endText(adding))\(adding < minutes ? " (4 h is the longest)" : "")  ·  ⌘K for another length",
                                   symbol: "plus.circle", group: "Focus", accessory: "Focus", verb: "Add Time",
                                   actions: others, remember: false) {
                add(adding)
            }]
        }
    }

    /// While a break runs, only ending it makes sense.
    private static func breakRows(_ command: Command) -> [PaletteCommand] {
        let timer = FocusTimer.shared
        guard command == .stop else {
            return [PaletteCommand(id: "focus.control.break", title: "You're on a break, \(timer.timeText) left",
                                   subtitle: "Only focus blocks can be paused or stretched. Open the Focus screen",
                                   symbol: "cup.and.saucer", group: "Focus", accessory: "Focus",
                                   verb: "Open Focus", remember: false) {
                Router.shared.pane = .focus
            }]
        }
        return [PaletteCommand(id: "focus.control.break", title: "End the break",
                               subtitle: "\(timer.timeText) of the break left", symbol: "forward.end",
                               group: "Focus", accessory: "Focus", verb: "End Break", remember: false) {
            timer.skipBreak()
            LauncherHUD.show("Break over", symbol: "forward.end")
        }]
    }

    /// "Ends at 3:45 pm instead of 3:30 pm", or how long is left once it's resumed.
    private static func endText(_ adding: Int) -> String {
        let timer = FocusTimer.shared
        guard let end = timer.endsAt else {
            let left = Int((timer.remaining / 60).rounded()) + adding
            return "Paused; \(FocusQuickStart.lengthText(left)) left after this"
        }
        let new = end.addingTimeInterval(Double(adding) * 60)
        return "Ends at \(new.formatted(date: .omitted, time: .shortened)) instead of \(end.formatted(date: .omitted, time: .shortened))"
    }

    // MARK: Doing it

    static func stop() {
        let timer = FocusTimer.shared
        let done = timer.elapsedMinutes
        timer.finishEarly()
        LauncherHUD.show(done >= 1 ? "Focus stopped, \(FocusQuickStart.lengthText(done)) kept" : "Focus stopped", symbol: "stop.circle")
    }

    static func add(_ minutes: Int) {
        let added = FocusTimer.shared.extend(minutes: minutes)
        if added > 0 {
            LauncherHUD.show("\(FocusQuickStart.lengthText(added)) added, \(FocusTimer.shared.timeText) left", symbol: "plus.circle")
        } else {
            LauncherHUD.show("Couldn't add time (4 h is the longest)", symbol: "clock.badge.exclamationmark")
        }
    }

    // MARK: Joey

    /// Joey's focus_timer "add_time". Returns what to tell Joey.
    static func addForJoey(minutes asked: Int?) -> String {
        let timer = FocusTimer.shared
        guard timer.isActive else { return "No focus block is running, so there's nothing to add time to. Offer to start one." }
        guard timer.phase == .focus else { return "The user is on a break (\(timer.timeText) left); only focus blocks can be extended." }
        let added = timer.extend(minutes: clamp(asked ?? usualExtra))
        guard added > 0 else { return "The block is already 4 hours long, the most it can be. Nothing added." }
        let when = timer.endsAt.map { ", ending at \($0.formatted(date: .omitted, time: .shortened))" } ?? " (it's paused)"
        return "Added \(FocusQuickStart.lengthText(added)). \(timer.timeText) left\(when)."
    }
}

/// The switches in Settings, Search, under "Focus from the search box".
struct FocusControlSettings: View {
    @AppStorage(FocusControl.key) private var isOn = true
    @AppStorage(FocusControl.joeyKey) private var joeyOn = true

    var body: some View {
        Toggle("Stop, pause and add time by typing", isOn: $isOn)
        Text("While a block runs, type \u{201C}stop focusing\u{201D}, \u{201C}pause focus\u{201D}, \u{201C}resume focus\u{201D}, \u{201C}add 15 minutes\u{201D} or \u{201C}+10\u{201D}. Stopping keeps the minutes done so far; ⌘K on the row stops without keeping them.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Toggle("Joey can add time to a block", isOn: $joeyOn)
        Text("Say or type \u{201C}give me another half an hour\u{201D} or \u{201C}add 15 minutes to my focus\u{201D} to Joey and he stretches the block. He could already stop and pause it.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

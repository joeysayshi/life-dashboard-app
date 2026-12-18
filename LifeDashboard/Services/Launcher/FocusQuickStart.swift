import SwiftUI

/// "focus essay 45" in the ⌘K box: one row that starts a 45-minute focus block called "essay",
/// filed under the area Life Dashboard guesses from the words. The guess is the same one the
/// Focus screen's timer makes (your own past blocks first, then the built-in words), so "essay"
/// means Mind if that's where your essay blocks went. Typing an area's name picks it outright
/// ("focus work emails 30", "focus #mind 45"), and ⌘K on the row offers the other areas and No area.
///
/// Lengths: "45", "45m", "45 min", "1h", "1.5h", "1h30", "for 45 min"; 1 to 180 minutes, and the
/// usual focus length when none is typed. With a length the row goes right to the top; without one
/// ("focus essay") it waits at the bottom, so searching for "focus by area" still finds screens first.
/// Starting counts the area as picked by you for that block (and remembers it, like the welcome
/// screen's area menu), so a guess can't swap it mid-block.
/// Switch: Settings, Search, "Focus from the search box" (UserDefaults launcher.focusQuick, on).
/// Nothing new is saved or sent; the block logs like any other.
///
/// Everyday words work too (23 Nov): "focus on the essay for an hour", "start focusing on emails for
/// half an hour", "focus for an hour and a half on work". Spoken lengths ("an hour", "two hours",
/// "forty five minutes", "a quarter of an hour") become minutes before the usual reading, and little
/// words at the ends of the name ("the", "my", "for") are dropped. Joey's focus_timer tool uses the
/// same start (startForJoey), so "focus on the essay for an hour" said or typed to Joey starts the
/// same block with the same area guess. Joey's switch: Settings, Search, under the ⌘K one
/// (UserDefaults assistant.focusWords, on); off means Joey starts the timer the old way.
@MainActor
enum FocusQuickStart {
    static let key = "launcher.focusQuick"

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    /// What was typed after "focus".
    struct Request {
        var label: String
        var minutes: Int?
        var area: LifeArea?
        /// A few words on where the area came from, for the row's subtitle.
        var why: String
    }

    // MARK: Rows for the search box

    /// The row for the top of the results: only when a length was typed.
    static func instantRows(_ query: String) -> [PaletteCommand] {
        guard isOn, let request = parse(query), request.minutes != nil else { return [] }
        return [row(request)]
    }

    /// The row for the bottom of the results: "focus essay" with no length.
    static func fallbackRows(_ query: String) -> [PaletteCommand] {
        guard isOn, let request = parse(query), request.minutes == nil else { return [] }
        return [row(request)]
    }

    private static func row(_ request: Request) -> PaletteCommand {
        let timer = FocusTimer.shared
        if timer.isActive {
            return PaletteCommand(id: "focus.quick", title: "A focus block is already running",
                                  subtitle: "\(timer.timeText) left. Open the Focus screen to pause or finish it",
                                  symbol: "timer", group: "Focus", accessory: "Focus", verb: "Open Focus",
                                  remember: false) {
                Router.shared.pane = .focus
            }
        }

        let minutes = request.minutes ?? AppStore.shared.data.settings.focusMinutes
        let label = request.label
        let area = request.area
        let title = label.isEmpty
            ? "Focus for \(lengthText(minutes))"
            : "Focus on \u{201C}\(label)\u{201D} for \(lengthText(minutes))"
        let subtitle = request.why + "  ·  ⌘K for another area"

        var actions: [PaletteAction] = LifeArea.allCases.filter { $0 != area }.map { other in
            PaletteAction(title: "Start as \(other.title)", symbol: other.symbol) {
                start(label: label, minutes: minutes, area: other)
            }
        }
        if area != nil {
            actions.append(PaletteAction(title: "Start with No area", symbol: "circle.dashed") {
                start(label: label, minutes: minutes, area: nil)
            })
        }
        actions.append(PaletteAction(title: "Open the Focus screen", symbol: "timer") {
            Router.shared.pane = .focus
        })

        return PaletteCommand(id: "focus.quick", title: title, subtitle: subtitle,
                              symbol: area?.symbol ?? "timer", group: "Focus",
                              keywords: "focus timer block start deep work",
                              accessory: area?.title ?? "No area", verb: "Start Focus",
                              actions: actions, remember: false) {
            start(label: label, minutes: minutes, area: area)
        }
    }

    /// Starts the block with that area kept for the whole of it, and says so in a small HUD.
    static func start(label: String, minutes: Int, area: LifeArea?) {
        let timer = FocusTimer.shared
        guard !timer.isActive else {
            Router.shared.pane = .focus
            return
        }
        let memory = FocusAreaMemory.shared
        memory.choose(area)
        memory.holdForBlock()
        timer.start(minutes: minutes, label: label.isEmpty ? nil : label)
        let on = area.map { " on \($0.title)" } ?? ""
        LauncherHUD.show("Focusing\(on) for \(lengthText(minutes))", symbol: "timer")
    }

    // MARK: Reading what was typed

    /// How a focus request can begin in the ⌘K box, longest first.
    private static let starts = ["start a focus block ", "start a focus session ", "start focusing ",
                                 "start focus ", "let's focus ", "lets focus ", "focusing ", "focus "]

    static func parse(_ query: String) -> Request? {
        let text = query.trimmingCharacters(in: .whitespaces)
        let lower = text.lowercased()
        guard let start = starts.first(where: { lower.hasPrefix($0) }) else { return nil }
        let tokens = spokenLengths(text.dropFirst(start.count).split(separator: " ").map(String.init))
        var minutes: Int?
        var area: LifeArea?
        var words: [String] = []

        var i = 0
        while i < tokens.count {
            let low = tokens[i].lowercased()
            let next = i + 1 < tokens.count ? tokens[i + 1].lowercased() : nil
            // "for 45 min": the "for" goes with the length.
            if minutes == nil, low == "for", let next, Double(next) != nil || withUnit(next) != nil {
                i += 1
                continue
            }
            // "on essay": a leading "on" isn't part of the name.
            if words.isEmpty, area == nil, low == "on", next != nil {
                i += 1
                continue
            }
            if minutes == nil, let number = Double(low), number > 0 {
                var value = number
                if let next, hourWords.contains(next) {
                    value *= 60
                    i += 1
                } else if let next, minuteWords.contains(next) {
                    i += 1
                }
                minutes = Int(value.rounded())
                i += 1
                continue
            }
            if minutes == nil, let found = withUnit(low) {
                minutes = found
                i += 1
                continue
            }
            if area == nil, let found = areaNamed(low) {
                area = found
                i += 1
                continue
            }
            words.append(tokens[i])
            i += 1
        }

        let label = tidy(words).joined(separator: " ")
        guard !label.isEmpty || minutes != nil || area != nil else { return nil }
        if let found = minutes { minutes = max(1, min(180, found)) }

        if let area {
            return Request(label: label, minutes: minutes, area: area, why: "\(area.title), as you typed")
        }
        let memory = FocusAreaMemory.shared
        if !label.isEmpty, memory.guessOn, let guess = memory.bestGuess(for: label) {
            let why = guess.word.isEmpty
                ? "\(guess.area.title), guessed"
                : guess.fromHistory
                    ? "\(guess.area.title), like your past \u{201C}\(guess.word)\u{201D} blocks"
                    : "\(guess.area.title), guessed from \u{201C}\(guess.word)\u{201D}"
            return Request(label: label, minutes: minutes, area: guess.area, why: why)
        }
        if let current = FocusTimer.shared.area {
            return Request(label: label, minutes: minutes, area: current, why: "\(current.title), same as the timer")
        }
        return Request(label: label, minutes: minutes, area: nil, why: "No area")
    }

    private static let minuteWords: Set<String> = ["m", "min", "mins", "minute", "minutes"]
    private static let hourWords: Set<String> = ["h", "hr", "hrs", "hour", "hours"]

    /// "45m", "45min", "1h", "1.5h", "1h30", "1h30m" as minutes; nil for anything else.
    static func withUnit(_ token: String) -> Int? {
        let digits = token.prefix(while: { $0.isNumber || $0 == "." })
        guard !digits.isEmpty, let first = Double(digits), first > 0 else { return nil }
        let rest = token.dropFirst(digits.count)
        guard !rest.isEmpty else { return nil }
        if minuteWords.contains(String(rest)) { return Int(first.rounded()) }
        let unit = rest.prefix(while: { $0.isLetter })
        guard hourWords.contains(String(unit)) else { return nil }
        let after = rest.dropFirst(unit.count)
        if after.isEmpty { return Int((first * 60).rounded()) }
        let extraDigits = after.prefix(while: { $0.isNumber })
        guard !extraDigits.isEmpty, let extra = Int(extraDigits), first == first.rounded() else { return nil }
        let tail = String(after.dropFirst(extraDigits.count))
        guard tail.isEmpty || minuteWords.contains(tail) else { return nil }
        return Int(first) * 60 + extra
    }

    /// An area's own name, with or without a "#".
    private static func areaNamed(_ token: String) -> LifeArea? {
        let name = token.hasPrefix("#") ? String(token.dropFirst()) : token
        return LifeArea.allCases.first { $0.title.lowercased() == name || $0.rawValue == name }
    }

    // MARK: Everyday words

    /// Numbers people say instead of type. "a"/"an" only count when an hour or minute word follows.
    private static let numberWords: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20,
        "twenty-five": 25, "thirty": 30, "thirty-five": 35, "forty": 40, "forty-five": 45,
        "fifty": 50, "fifty-five": 55, "sixty": 60, "ninety": 90, "couple": 2
    ]

    /// Set phrases for common lengths, checked before counting words.
    private static let lengthPhrases: [([String], Int)] = [
        (["three", "quarters", "of", "an", "hour"], 45),
        (["a", "quarter", "of", "an", "hour"], 15),
        (["quarter", "of", "an", "hour"], 15),
        (["a", "quarter", "hour"], 15),
        (["half", "an", "hour"], 30),
        (["a", "half", "hour"], 30),
        (["half", "hour"], 30)
    ]

    /// Turns spoken lengths into the short form the reading above understands:
    /// "an hour" → "60m", "half an hour" → "30m", "an hour and a half" → "90m",
    /// "two hours" → "120m", "forty five minutes" → "45m", "an hour and 20 minutes" → "80m".
    /// Every other word is left exactly as typed.
    static func spokenLengths(_ tokens: [String]) -> [String] {
        let lows = tokens.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        func low(_ j: Int) -> String? { j < lows.count ? lows[j] : nil }
        var out: [String] = []
        var i = 0
        while i < tokens.count {
            if let found = spokenLength(at: i, low) {
                out.append("\(found.0)m")
                i += found.1
            } else {
                out.append(tokens[i])
                i += 1
            }
        }
        return out
    }

    /// The length starting at word i, if there is one: (minutes, how many words it used).
    private static func spokenLength(at i: Int, _ low: (Int) -> String?) -> (Int, Int)? {
        for (words, minutes) in lengthPhrases
        where words.indices.allSatisfy({ low(i + $0) == words[$0] }) {
            return (minutes, words.count)
        }
        guard let first = low(i) else { return nil }
        var j = i
        var value: Double
        if first == "a", low(i + 1) == "couple", low(i + 2) == "of" {
            value = 2
            j += 3
        } else if let n = numberWords[first] {
            value = n
            j += 1
            if n == 2, first == "couple", low(j) == "of" { j += 1 }
        } else if let n = Double(first), n > 0 {
            value = n
            j += 1
        } else {
            return nil
        }
        // "forty five", "twenty five"
        if value >= 20, value < 100, value.truncatingRemainder(dividingBy: 10) == 0,
           let next = low(j), let n = numberWords[next], n >= 1, n <= 9, next != "a", next != "an" {
            value += n
            j += 1
        }
        // "two and a half hours"
        var half = false
        if low(j) == "and", low(j + 1) == "a", low(j + 2) == "half" {
            half = true
            j += 3
        }
        guard let unit = low(j) else { return nil }
        if hourWords.contains(unit) {
            j += 1
            var minutes = (value + (half ? 0.5 : 0)) * 60
            if !half, low(j) == "and", low(j + 1) == "a", low(j + 2) == "half" {
                // "an hour and a half"
                minutes += 30
                j += 3
            } else if low(j) == "and", let more = low(j + 1),
                      let extra = numberWords[more] ?? Double(more), more != "a", more != "an",
                      let unit2 = low(j + 2), minuteWords.contains(unit2) {
                // "an hour and twenty minutes"
                minutes += extra
                j += 3
            }
            return (Int(minutes.rounded()), j - i)
        }
        if minuteWords.contains(unit), !half {
            return (Int(value.rounded()), j + 1 - i)
        }
        return nil
    }

    /// Drops little words around the name: "the essay for" → "essay", "my emails." → "emails".
    static func tidy(_ words: [String]) -> [String] {
        var kept = words.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:")) }
            .filter { !$0.isEmpty }
        let leading: Set<String> = ["the", "my", "a", "an", "some", "on", "with"]
        let trailing: Set<String> = ["for", "until", "till", "then", "now", "please", "and", "on"]
        while let word = kept.first, leading.contains(word.lowercased()) { kept.removeFirst() }
        while let word = kept.last, trailing.contains(word.lowercased()) { kept.removeLast() }
        return kept
    }

    // MARK: Joey

    static let joeyKey = "assistant.focusWords"

    /// Joey can start a block with a length and the guessed area (Settings, Search, on).
    static var joeyOn: Bool {
        UserDefaults.standard.object(forKey: joeyKey) as? Bool ?? true
    }

    /// Joey's focus_timer "start" when the timer is idle: the same block the ⌘K row starts.
    /// The label may still hold everyday words ("the essay for an hour"); they're read the same way.
    /// areaName is a LifeArea raw value or title, "none" for No area, or empty to guess.
    /// Returns what to tell Joey.
    static func startForJoey(label rawLabel: String, minutes askedMinutes: Int?, areaName: String) -> String {
        let timer = FocusTimer.shared
        guard !timer.isActive else {
            let state = timer.status == .paused ? "paused" : "running"
            return "A focus block is already \(state) with \(timer.timeText) left. Ask the user whether to stop it before starting another."
        }
        let request = parse("focus " + rawLabel)
        let label = request?.label ?? ""
        let minutes = max(1, min(180, askedMinutes ?? request?.minutes ?? AppStore.shared.data.settings.focusMinutes))

        var area: LifeArea?
        var why: String
        let name = areaName.lowercased()
        if name == "none" || name == "no area" {
            area = nil
            why = "No area, as asked"
        } else if let named = LifeArea.allCases.first(where: { $0.rawValue == name || $0.title.lowercased() == name }) {
            area = named
            why = "\(named.title), as asked"
        } else if let request {
            area = request.area
            why = request.why
        } else if let current = timer.area {
            area = current
            why = "\(current.title), same as the timer"
        } else {
            area = nil
            why = "No area"
        }

        start(label: label, minutes: minutes, area: area)
        let ends = Date().addingTimeInterval(Double(minutes) * 60).formatted(date: .omitted, time: .shortened)
        let what = label.isEmpty ? "" : " on \u{201C}\(label)\u{201D}"
        return "Started a \(lengthText(minutes)) focus block\(what), ending at \(ends). Area: \(why). The user can change the area on the Focus screen."
    }

    static func lengthText(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}

/// The switch in Settings, Search.
struct FocusQuickStartSettings: View {
    @AppStorage(FocusQuickStart.key) private var isOn = true
    @AppStorage(FocusQuickStart.joeyKey) private var joeyOn = true

    var body: some View {
        Toggle("Start focus blocks by typing \u{201C}focus\u{201D}", isOn: $isOn)
        Text("Type \u{201C}focus essay 45\u{201D} to start a 45 min block called essay. The area is guessed like on the Focus screen's timer (your past blocks first), or type it: \u{201C}focus work emails 1h\u{201D}. ⌘K on the row picks another area. Everyday words work too: \u{201C}focus on the essay for an hour\u{201D}.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Toggle("Joey can start focus blocks the same way", isOn: $joeyOn)
        Text("Say or type \u{201C}focus on the essay for an hour\u{201D} to Joey and he starts a 60 min block called essay, with the same area guess. Off: Joey starts the timer at your usual length with no guess.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

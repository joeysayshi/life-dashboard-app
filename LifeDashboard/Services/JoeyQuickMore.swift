import Foundation

// MARK: - More easy questions Joey answers straight away (overnight, 12–13 Dec)

/// The next step on from JoeyQuick (the time, the date, today's calendar): more questions Joey can
/// answer on this Mac with no AI call, so they come back at once.
///
/// - "flip a coin" · "roll a dice" / "roll a d20" · "pick a number between 1 and 10"
/// - "what's the weather" / "how's the weather" · "will it rain today?" · "when's sunset?" / "when's sunrise?"
/// - "what's the moon tonight?" / "moon phase" · "what week is it?" · "how many days until christmas?"
/// - "what's left on my list?" · "which habits are left?" · "how much have I focused today?"
/// - "how long left on the timer?" / "how long left on the pasta?" (Joey's timers)
/// Weather comes from what Today already fetched (nothing new is asked for); with no weather yet, the
/// question goes to the AI as before. Anything with more words goes to the AI too.
/// Switch: Settings, Joey, "Memory and conversation": "Answer more easy questions instantly"
/// (UserDefaults joey.quickMore, on). Nothing is stored or sent anywhere.
@MainActor
enum JoeyQuickMore {
    nonisolated static let key = "joey.quickMore"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static func instant(_ raw: String) -> String? {
        let raw = raw.components(separatedBy: "\n\n(In JARVIS mode").first ?? raw
        guard isOn, JoeyQuick.isOn else { return nil }
        let text = JoeyQuick.clean(raw)
        guard !text.isEmpty, text.count <= 80 else { return nil }
        let now = Date()

        // Coins, dice and numbers.
        if ["flip a coin", "toss a coin", "heads or tails", "flip coin", "coin flip", "flip a coin for me"].contains(text) {
            return Bool.random() ? "Heads." : "Tails."
        }
        if let dice = diceAnswer(text) { return dice }
        if let number = numberAnswer(text) { return number }

        // The sky and the calendar.
        if ["what's the moon tonight", "moon phase", "what's the moon phase", "what phase is the moon", "what's the moon like tonight",
            "what's the moon doing", "is it a full moon", "is it a full moon tonight", "when's the next full moon", "when's the full moon"].contains(text) {
            let m = LauncherToolsCore.moonPhase(now)
            let next = m.daysToFull == 0 ? "It's full tonight." : "Full moon in \(m.daysToFull) day\(m.daysToFull == 1 ? "" : "s")."
            return "\(m.name), \(m.lit)% lit. \(next)"
        }
        if ["what week is it", "what's the week number", "week number", "which week is it", "what week are we in"].contains(text) {
            let w = Calendar(identifier: .iso8601).component(.weekOfYear, from: now)
            return "It's week \(w)."
        }
        if let days = daysAnswer(text, now: now) { return days }

        // Weather Today already has.
        if let weather = weatherAnswer(text) { return weather }

        // Your own day.
        if ["what's left on my list", "what's left today", "what's on my list", "what's on my list today", "what's on my to do list",
            "what's left to do", "what do i still have to do", "what's still on my list", "what's on today's list"].contains(text) {
            let open = AppStore.shared.todayTasks.filter { !$0.isDone }
            if open.isEmpty { return "Nothing left on today's list." }
            let names = open.prefix(5).map(\.title)
            let more = open.count > 5 ? ", and \(open.count - 5) more" : ""
            return "\(open.count) left: \(listed(Array(names)))\(more)."
        }
        if ["which habits are left", "what habits are left", "what habits have i got left", "how are my habits", "how are my habits going",
            "what habits do i still need to do", "habits left", "which habits haven't i done"].contains(text) {
            let habits = AppStore.shared.habits(scheduledOn: now)
            guard !habits.isEmpty else { return "No habits are planned for today." }
            let left = habits.filter { !$0.isDone(on: now) }
            if left.isEmpty { return "All \(habits.count) habits done today. Nice." }
            return "\(habits.count - left.count) of \(habits.count) done. Still to do: \(listed(left.map(\.name)))."
        }
        if ["how much have i focused today", "how long have i focused today", "how much focus today", "how much did i focus today",
            "focus today", "how's my focus today", "how much focus have i done today"].contains(text) {
            let minutes = AppStore.shared.focusMinutes(on: now)
            let blocks = AppStore.shared.focusSessions(on: now).count
            if minutes == 0 { return "No focus time yet today." }
            return "\(JoeyTimers.lengthText(TimeInterval(minutes * 60))) of focus today, in \(blocks) block\(blocks == 1 ? "" : "s")."
        }

        // Joey's timers.
        // "pause the pasta" / "carry on with the pasta" (Services/JoeyTimerPause.swift; off at first).
        if let paused = JoeyTimerPause.instant(text) { return paused }
        if let timer = timerAnswer(text, now: now) { return timer }
        return nil
    }

    // MARK: Pieces

    private static func listed(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return items[0] + " and " + items[1]
        default: return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        }
    }

    private static func diceAnswer(_ text: String) -> String? {
        let plain = ["roll a dice", "roll a die", "roll the dice", "roll dice", "roll a dice for me"]
        if plain.contains(text) { return "You rolled a \(Int.random(in: 1...6))." }
        guard let match = text.range(of: #"^roll (?:a |an )?(?:(\d+) )?d(\d+)$"#, options: .regularExpression) else { return nil }
        let spec = String(text[match]).replacingOccurrences(of: "roll ", with: "").replacingOccurrences(of: "a ", with: "")
            .replacingOccurrences(of: "an ", with: "").replacingOccurrences(of: " ", with: "")
        guard let answer = LauncherToolsCore.dice(spec) else { return nil }
        return "You rolled \(answer.answer)."
    }

    private static func numberAnswer(_ text: String) -> String? {
        let pattern = #"^(?:pick|choose|give me) a (?:random )?number (?:between|from) (\d+) (?:and|to) (\d+)$"#
        guard text.range(of: pattern, options: .regularExpression) != nil else { return nil }
        let a = Int(text.replacingOccurrences(of: pattern, with: "$1", options: .regularExpression)) ?? 1
        let b = Int(text.replacingOccurrences(of: pattern, with: "$2", options: .regularExpression)) ?? 10
        guard abs(b - a) < 1_000_000_000 else { return nil }
        return "\(Int.random(in: min(a, b)...max(a, b)))."
    }

    private static func daysAnswer(_ text: String, now: Date) -> String? {
        let pattern = #"^(?:how many days|how long) (?:is it )?(?:until|till|til|to|before) (.+)$"#
        guard text.range(of: pattern, options: .regularExpression) != nil else { return nil }
        let what = text.replacingOccurrences(of: pattern, with: "$1", options: .regularExpression)
        // Only named days and plain dates; "how long until my meeting" goes to the AI.
        guard let answer = LauncherToolsCore.days("until " + what, now: now) else { return nil }
        let n = Int(answer.copy) ?? 0
        if n == 0 { return "That's today." }
        return "\(answer.answer) until \(what.prefix(1).uppercased() + what.dropFirst())."
    }

    private static func weatherAnswer(_ text: String) -> String? {
        guard let snapshot = WeatherService.shared.snapshot else { return nil }
        let city = AppStore.shared.data.settings.city
        let place = city.isEmpty ? "" : " in \(city)"
        if ["what's the weather", "what's the weather like", "how's the weather", "weather", "what's the weather today",
            "what's the weather like today", "how's the weather today", "what's it like outside", "what's the temperature",
            "how hot is it", "how cold is it", "what's the temperature outside", "how warm is it"].contains(text) {
            var line = "\(Int(snapshot.temperature.rounded()))° and \(WeatherCode.text(snapshot.code).lowercased())\(place)"
            if let today = snapshot.today {
                line += ", high \(Int(today.high.rounded()))°, low \(Int(today.low.rounded()))°"
                if let rain = today.rainChance, rain >= 30 { line += ", \(rain)% chance of rain" }
            }
            return line + "."
        }
        if ["what should i wear", "what should i wear today", "do i need a jacket", "do i need a jacket today", "should i wear a jacket",
            "is it cold outside", "is it warm outside", "what to wear", "what should i wear outside"].contains(text) {
            return TodayFreeTime.wear(now: snapshot.temperature, high: snapshot.today?.high, low: snapshot.today?.low,
                                      rain: snapshot.today?.rainChance) + ". It's \(Int(snapshot.temperature.rounded()))° now."
        }
        if ["will it rain today", "is it going to rain", "is it going to rain today", "will it rain", "do i need an umbrella",
            "do i need an umbrella today", "chance of rain", "what's the chance of rain", "any rain today"].contains(text) {
            guard let rain = snapshot.today?.rainChance else { return nil }
            switch rain {
            case ..<20: return "Unlikely, \(rain)% chance of rain today."
            case ..<50: return "Maybe, \(rain)% chance of rain today."
            default: return "Probably, \(rain)% chance of rain today. Take an umbrella."
            }
        }
        if ["when's sunset", "what time's sunset", "what time is sunset", "when does the sun set", "what time does the sun set", "sunset"].contains(text) {
            guard let set = snapshot.sunset else { return nil }
            return "Sunset is at \(set.formatted(date: .omitted, time: .shortened))."
        }
        if ["when's sunrise", "what time's sunrise", "what time is sunrise", "when does the sun rise", "what time does the sun rise", "sunrise"].contains(text) {
            guard let rise = snapshot.sunrise else { return nil }
            return "Sunrise is at \(rise.formatted(date: .omitted, time: .shortened))."
        }
        return nil
    }

    private static func timerAnswer(_ text: String, now: Date) -> String? {
        let pattern = #"^how (?:long|much time)(?: is)? left on (?:the |my )?(.+?)(?: timer)?$"#
        let general = ["how long left on the timer", "how long's left on the timer", "how long left", "any timers", "are any timers running",
                       "what timers are running", "how long left on my timer", "time left on the timer"]
        let timers = JoeyTimers.shared
        guard JoeyTimers.isOn else { return nil }
        var item: JoeyTimers.Item?
        if general.contains(text) {
            if timers.items.isEmpty { return "No timers are running." }
            if timers.items.count > 1 {
                return timers.items.map { "\(JoeyTimers.title($0)): \(JoeyTimers.lengthText(JoeyTimers.left($0, now: now))) left\($0.paused == nil ? "" : " (paused)")" }.joined(separator: ". ") + "."
            }
            item = timers.items.first
        } else if text.range(of: pattern, options: .regularExpression) != nil {
            let name = text.replacingOccurrences(of: pattern, with: "$1", options: .regularExpression)
            item = timers.find(name)
            if item == nil { return nil }
        } else {
            return nil
        }
        guard let item else { return nil }
        return "\(JoeyTimers.lengthText(max(0, JoeyTimers.left(item, now: now)))) left on the \(JoeyTimers.title(item).lowercased())\(item.paused == nil ? "" : ", paused")."
    }
}

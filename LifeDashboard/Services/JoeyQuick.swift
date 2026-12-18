import SwiftUI
import EventKit

/// Easy questions answered straight away (Joey asked on 5 Dec 2026: "if it's an easy question and it has
/// that in its memory, it should answer like immediately; harder questions take longer"). So Joey's
/// questions are split in two:
/// - Easy ones are answered here, on this Mac, with no AI call: the time, the date, what's on the calendar
///   today, what's next, and things Joey was told to remember ("what's my gate code?" style questions,
///   answered only when a saved fact's name matches exactly).
/// - Anything else goes to the AI as before, and Assistant says a short holding line ("Give me a sec.")
///   out loud first, so the wait isn't silent (Assistant.holdingLine).
///
/// Words it understands (with or without "Joey", "hey Joey", "please", "can you tell me"):
/// "what time is it?", "what's the time?", "what's the date?", "what day is it?", "what's today's date?",
/// "what's on today?", "what's my schedule?", "what have I got on today?", "what's on my calendar today?",
/// "what's next?", "what's my next meeting?", "when's my next event?", "what's my wifi name?",
/// "do you remember my locker number?", "what did I tell you my sister's birthday is?".
/// "What time is it in Tokyo?" and anything with more words goes to the AI.
///
/// The calendar is only read when Calendar access is already allowed (it never asks); without it the
/// question goes to the AI. Facts come from what's saved on this Mac (store.data.memory) and the copy of
/// joey-server's memory Joey fetched for his last answer. Facts whose name looks secret (password, PIN,
/// passcode) are left to the AI. Nothing new is stored or sent anywhere.
/// Switch: Settings, Joey, "Memory and conversation": "Answer easy questions instantly"
/// (UserDefaults joey.quickAnswers, on).
@MainActor
enum JoeyQuick {
    nonisolated static let key = "joey.quickAnswers"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    enum Ask: Equatable {
        case time, date, today, next
        case fact(String)
    }

    /// The answer, or nil when it isn't an easy question (or Joey doesn't know it here), so the AI takes it.
    static func instant(_ raw: String) -> String? {
        // What you're pointing at in JARVIS mode is added for the AI only (as in JoeyFast).
        let raw = raw.components(separatedBy: "\n\n(In JARVIS mode").first ?? raw
        guard isOn, let ask = ask(in: raw) else { return nil }
        switch ask {
        case .time: return timeAnswer()
        case .date: return dateAnswer()
        case .today: return todayAnswer()
        case .next: return nextAnswer()
        case .fact(let name): return factAnswer(name)
        }
    }

    // MARK: Understanding the question

    /// Plain lowercase words (keeping apostrophes), with friendly words at the start and end taken off.
    nonisolated static func clean(_ raw: String) -> String {
        var text = raw.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: #"[^a-z0-9' ]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        var trimmed = true
        while trimmed {
            trimmed = false
            for lead in ["hey joey ", "hi joey ", "ok joey ", "okay joey ", "joey ", "hey jarvis ", "jarvis ",
                         "please ", "can you ", "could you ", "would you ", "will you ", "ok ", "okay ", "so ",
                         "just ", "quickly ", "quick ", "um ", "uh ", "tell me ", "let me know ", "remind me "]
                where text.hasPrefix(lead) {
                text = String(text.dropFirst(lead.count)); trimmed = true
            }
            for tail in [" please", " for me", " thanks", " thank you", " joey", " jarvis", " mate", " again"]
                where text.hasSuffix(tail) {
                text = String(text.dropLast(tail.count)); trimmed = true
            }
        }
        return text
            .replacingOccurrences(of: #"\bwhats\b"#, with: "what's", options: .regularExpression)
            .replacingOccurrences(of: #"\bwhat is\b"#, with: "what's", options: .regularExpression)
            .replacingOccurrences(of: #"\bwhens\b"#, with: "when's", options: .regularExpression)
            .replacingOccurrences(of: #"\bwhen is\b"#, with: "when's", options: .regularExpression)
            .replacingOccurrences(of: #"\btodays\b"#, with: "today's", options: .regularExpression)
    }

    private nonisolated static let timePhrases: Set<String> = [
        "what time is it", "what time's it", "what's the time", "what's the time now", "what time is it now",
        "time", "the time", "the time now", "time now", "time check", "got the time", "have you got the time",
        "do you have the time", "what's the current time", "current time", "what time do you have",
        "what time have you got", "what's the time right now", "what time is it right now",
    ]
    private nonisolated static let datePhrases: Set<String> = [
        "what's the date", "what's the date today", "what's today's date", "the date", "today's date", "date",
        "what day is it", "what day is it today", "what day's it", "what day is today", "what's today",
        "what's the day", "what's the day today", "what day of the week is it", "what's the date today",
        "what date is it", "what date is it today", "what's the date and day", "what's the day and date",
        "what month is it", "what's the month", "what year is it",
    ]
    private nonisolated static let todayPhrases: Set<String> = [
        "what's on today", "what's on", "what have i got on today", "what have i got today", "what've i got on today",
        "what do i have on today", "what do i have today", "what am i doing today", "what's my schedule",
        "what's my schedule today", "what's my schedule for today", "my schedule", "today's schedule",
        "what's on my calendar", "what's on my calendar today", "what's in my calendar today",
        "what's on the calendar today", "what's on my schedule today", "what's my day look like",
        "what does my day look like", "what does today look like", "how's my day looking", "how's today looking",
        "do i have anything today", "do i have anything on today", "anything on today", "am i busy today",
        "do i have any meetings today", "any meetings today", "what meetings do i have today",
        "what's happening today", "what's the plan today", "what's the plan for today", "what's my plan today",
        "what's my day like", "what's on for today", "what events do i have today",
    ]
    private nonisolated static let nextPhrases: Set<String> = [
        "what's next", "what's next on my calendar", "what's next today", "what's my next meeting",
        "what's my next event", "what's my next appointment", "when's my next meeting", "when's my next event",
        "when's my next appointment", "what do i have next", "what have i got next", "what's coming up",
        "what's coming up next", "what's up next", "next event", "next meeting", "my next meeting",
        "where's my next meeting", "what time's my next meeting", "what time is my next meeting",
    ]
    /// "what's my X" sounds like a fact, but these X are other things Joey (or the AI) handles.
    private nonisolated static let notFacts: Set<String> = [
        "schedule", "day", "plan", "calendar", "next meeting", "next event", "next appointment", "name",
        "battery", "weather", "location", "ip", "ip address", "email", "emails", "mail", "inbox", "messages",
        "tasks", "list", "lists", "reminders", "streak", "focus", "goal", "goals", "screen time", "habits",
        "week", "month", "year", "mood", "heart rate", "steps", "sleep", "song", "music",
    ]

    nonisolated static func ask(in raw: String) -> Ask? {
        let text = clean(raw)
        guard !text.isEmpty, text.count <= 80 else { return nil }
        if timePhrases.contains(text) { return .time }
        if datePhrases.contains(text) { return .date }
        if todayPhrases.contains(text) { return .today }
        if nextPhrases.contains(text) { return .next }
        // Saved facts: "what's my locker number", "do you remember my wifi name", "what did i tell you my X was".
        let factPatterns = [
            #"^(?:what's|what was|what're|what are) my (.+?)(?: again)?$"#,
            #"^do you (?:remember|know|recall) (?:what )?my (.+?)(?: is| was| are)?$"#,
            #"^what did i (?:say|tell you) my (.+?) (?:is|was|are|were)$"#,
            #"^what my (.+?) (?:is|was|are|were)$"#,
            #"^(?:what's|what was) the (.+?) (?:you|that you) (?:remembered|saved)$"#,
        ]
        for pattern in factPatterns {
            guard let found = text.range(of: pattern, options: .regularExpression) else { continue }
            let whole = String(text[found])
            let name = whole.replacingOccurrences(of: pattern, with: "$1", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.split(separator: " ").count <= 5, !notFacts.contains(name) else { return nil }
            return .fact(name)
        }
        return nil
    }

    // MARK: Answers

    private static func timeAnswer() -> String {
        let now = Date()
        let time = now.formatted(date: .omitted, time: .shortened)
        return "It's \(time)."
    }

    private static func dateAnswer() -> String {
        let now = Date()
        let day = now.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
        return "It's \(day)."
    }

    private static var calendarAllowed: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    private static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private static func place(_ event: AgendaEvent) -> String {
        let first = event.location.components(separatedBy: "\n").first ?? ""
        return first.isEmpty ? "" : " (\(first))"
    }

    private static func listed(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return items[0] + " and " + items[1]
        default: return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        }
    }

    /// What's left on the calendar today. Nil without Calendar access, so the AI can say what's wrong.
    private static func todayAnswer() -> String? {
        guard calendarAllowed else { return nil }
        let now = Date()
        let start = Day.start(now)
        let end = Day.adding(1, to: start)
        let events = CalendarService.shared.upcoming(days: 1).filter { event in
            event.isAllDay ? (event.start < end && event.end > start) : (event.start < end && event.end > now)
        }
        let allDay = events.filter(\.isAllDay).map(\.title)
        let timed = events.filter { !$0.isAllDay }.sorted { $0.start < $1.start }
        var parts: [String] = []
        if timed.isEmpty {
            parts.append("Nothing else on your calendar today.")
        } else {
            let lines = timed.prefix(6).map { event -> String in
                if event.start <= now { return "\(event.title) until \(time(event.end))\(place(event))" }
                return "\(event.title) at \(time(event.start))\(place(event))"
            }
            let count = timed.count
            parts.append("You've got \(count) \(count == 1 ? "thing" : "things") left today: \(listed(Array(lines)))\(count > 6 ? ", and \(count - 6) more" : "").")
        }
        if !allDay.isEmpty { parts.append("All day: \(listed(allDay)).") }
        return parts.joined(separator: " ")
    }

    /// The event on now, or the next one in the coming week.
    private static func nextAnswer() -> String? {
        guard calendarAllowed else { return nil }
        let now = Date()
        let timed = CalendarService.shared.upcoming(days: 7).filter { !$0.isAllDay && $0.end > now }
            .sorted { $0.start < $1.start }
        guard let first = timed.first(where: { $0.start > now }) ?? timed.first else {
            return "Nothing on your calendar for the next week."
        }
        if first.start <= now {
            var line = "Right now: \(first.title)\(place(first)) until \(time(first.end))."
            if let after = timed.first(where: { $0.start > now }), Calendar.current.isDateInToday(after.start) {
                line += " Then \(after.title) at \(time(after.start))\(place(after))."
            }
            return line
        }
        let minutes = Int(first.start.timeIntervalSince(now) / 60)
        let when: String
        if Calendar.current.isDateInToday(first.start) {
            when = minutes < 60 ? "at \(time(first.start)), in \(max(1, minutes)) \(minutes == 1 ? "minute" : "minutes")"
                                : "at \(time(first.start))"
        } else if Calendar.current.isDateInTomorrow(first.start) {
            when = "tomorrow at \(time(first.start))"
        } else {
            when = "\(first.start.formatted(.dateTime.weekday(.wide))) at \(time(first.start))"
        }
        return "Next up: \(first.title) \(when)\(place(first))."
    }

    /// Names compared without case, underscores, "my", or British/American spelling.
    nonisolated static func normal(_ name: String) -> String {
        var text = name.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: #"[_\-.:]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[^a-z0-9' ]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        for lead in ["my ", "user's ", "users ", "user ", "joey's ", "the "] where text.hasPrefix(lead) {
            text = String(text.dropFirst(lead.count))
        }
        let swaps = [("favourite", "favorite"), ("colour", "color"), ("number", "no"), ("num", "no"), ("'s", "s")]
        for (from, to) in swaps {
            text = text.replacingOccurrences(of: #"\b\#(from)\b"#, with: to, options: .regularExpression)
        }
        return text
    }

    /// Facts that look like secrets are left to the AI.
    private nonisolated static func looksSecret(_ name: String) -> Bool {
        name.range(of: #"\b(?:password|passcode|passwords|pin|pins|secret|api key|token|login|card no|cvv|security code)\b"#,
                   options: .regularExpression) != nil
    }

    /// Only an exact name match (give or take word order), so a near miss goes to the AI instead of a wrong answer.
    private static func factAnswer(_ name: String) -> String? {
        let wanted = normal(name)
        guard !wanted.isEmpty, !looksSecret(wanted) else { return nil }
        let wantedWords = Set(wanted.split(separator: " "))
        var pool = AppStore.shared.data.memory
        pool += Assistant.shared.serverMemory.facts
        let hits = pool.filter { fact in
            let key = normal(fact.key)
            return key == wanted || Set(key.split(separator: " ")) == wantedWords
        }
        guard let best = hits.max(by: { $0.updatedAt < $1.updatedAt }) else { return nil }
        let value = best.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !looksSecret(normal(best.key)) else { return nil }
        let plural = name.hasSuffix("s") && !name.hasSuffix("ss") && !name.hasSuffix("us")
        return "Your \(name) \(plural ? "are" : "is") \(value)\(value.hasSuffix(".") ? "" : ".")"
    }
}

/// Settings, Joey, "Memory and conversation": the two halves of "easy questions instantly, harder ones take a sec".
struct JoeyQuickSettings: View {
    @AppStorage(JoeyQuick.key) private var quick = true
    @AppStorage(Assistant.holdingKey) private var holding = true
    @AppStorage(JoeyQuickMore.key) private var more = true

    var body: some View {
        Toggle("Answer easy questions instantly", isOn: $quick)
            .help("The time, the date, what\u{2019}s on today, what\u{2019}s next, and things Joey was told to remember (\u{201C}what\u{2019}s my locker number?\u{201D}) are answered straight away on this Mac, with no AI call. Anything else goes to the AI as usual.")
        // Coins, dice, weather, the moon, your list, habits and timers (Services/JoeyQuickMore.swift).
        Toggle("Answer more easy questions instantly (weather, coin flips, what's left on my list)", isOn: $more)
            .disabled(!quick)
            .help("\u{201C}What's the weather?\u{201D}, \u{201C}will it rain today?\u{201D}, \u{201C}when's sunset?\u{201D}, \u{201C}flip a coin\u{201D}, \u{201C}roll a d20\u{201D}, \u{201C}what's the moon tonight?\u{201D}, \u{201C}how many days until christmas?\u{201D}, \u{201C}what's left on my list?\u{201D}, \u{201C}which habits are left?\u{201D}, \u{201C}how long left on the pasta?\u{201D}: answered on this Mac with no AI call.")
        Toggle("Say \u{201C}Give me a sec\u{201D} while Joey thinks", isOn: $holding)
            .help("When a question goes to the AI and Joey answers out loud, he says a short line like \u{201C}Give me a sec.\u{201D} or \u{201C}Let me check.\u{201D} first, so the wait isn\u{2019}t silent. Very quick answers skip it.")
    }
}

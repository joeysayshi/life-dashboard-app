import Foundation

/// Move it from Joey's list (daily feature, 29 Nov, Joey's own request at the top of the ideas list):
/// after Joey reads out "what's due today?" (Views/Joey/ChatCopyDue.swift), say "move number 2 to
/// tomorrow" or "push the dentist to Friday" and its due date changes straight away, in Tasks or in
/// Apple Reminders, wherever that one lives.
///
/// Words it understands (with or without "Joey", "please", "can you", "I'll"):
/// - "move number 2 to tomorrow", "push the dentist to Friday", "do number 3 tomorrow instead",
///   "postpone the essay till Monday", "leave number 1 till the weekend", "reschedule it for the 5th",
///   "move number 2 to 12 December", "move it to next week", "number 2 can wait till Friday"
/// - a day later: "push number 2 back a day", "push it back", "snooze the dentist", "bump it 2 days",
///   "push it back a week" (an overdue one counts from today, so "push it back" means tomorrow)
/// - a time for a reminder: "move the dentist to tomorrow at 3pm", "move number 2 to 5pm"
///   (tasks only have a day, so a time is left off them; a reminder with a time keeps it when only the day changes)
/// - more than one: "move 2 and 3 to Friday", "move everything to tomorrow", "move the overdue ones to today"
/// - "move it back" or "undo the move" puts the old dates back (10 minutes)
///
/// It only listens for 30 minutes after "what's due today?" and only to the things Joey read out, so
/// "move Safari to the left" (window places) and other "move" words still go where they went before.
/// It's one of Joey's instant commands (JoeyFast, no AI call). Tasks change through AppStore (synced
/// like any change on the Tasks screen); Reminders through RemindersStore (EventKit), only while
/// "Let Joey use Reminders" is on, and a reminder with a time keeps its alert at the new time.
/// Nothing new is sent anywhere. Texted requests (TextLink) never come here.
/// Switch in Settings, Joey, "Memory and conversation": "Move things after \u{201C}what\u{2019}s due today?\u{201D}"
/// (UserDefaults joey.chatCopy.move, on).
@MainActor
enum ChatCopyMove {
    nonisolated static let key = "joey.chatCopy.move"
    /// How many times the "say move it back" hint has been added (shown the first 3 times).
    nonisolated static let hintsKey = "joey.chatCopy.move.hints"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// How long "move it back" can take back the last move.
    static let undoLife: TimeInterval = 10 * 60

    typealias Entry = ChatCopyDue.Entry

    /// Where the new date lands: a day, so many days later than it was, or the same day (a new time only).
    enum Target: Equatable {
        case day(Date)
        case later(Int)
        case sameDay
    }

    struct Plan: Equatable {
        var target: Target
        var hour: Int?
        var minute: Int = 0
    }

    /// The last move, with each thing as it was before and after, for "move it back".
    private static var lastMoved: [(before: Entry, after: Entry)] = []
    private static var movedAt: Date = .distantPast

    // MARK: Understanding the request

    /// The request in plain lowercase words (keeping ":" for times), with friendly words taken off.
    private static func clean(_ raw: String) -> String {
        var text = raw.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: #"(\d)\.(\d)"#, with: "$1:$2", options: .regularExpression)
            .replacingOccurrences(of: #"[^a-z0-9': ]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"\b([ap]) m\b"#, with: "$1m", options: .regularExpression)
        var trimmed = true
        while trimmed {
            trimmed = false
            for lead in ["hey joey ", "joey ", "hey jarvis ", "jarvis ", "please ", "can you ", "could you ",
                         "would you ", "will you ", "ok ", "okay ", "just ", "so ", "and ", "yep ", "yeah ",
                         "right ", "also ", "oh ", "actually ", "i'll ", "ill ", "i will ", "i'm going to ",
                         "im going to ", "i want to ", "let's ", "lets ", "i'd rather ", "id rather "] where text.hasPrefix(lead) {
                text = String(text.dropFirst(lead.count)); trimmed = true
            }
            for tail in [" please", " for me", " thanks", " thank you", " joey", " instead", " then",
                         " for now", " on my list", " in reminders", " in my tasks"] where text.hasSuffix(tail) {
                text = String(text.dropLast(tail.count)); trimmed = true
            }
        }
        return text
    }

    private static let verbs = [
        "move ", "push back ", "push ", "shift ", "bump ", "postpone ", "put off ", "defer ", "reschedule ",
        "snooze ", "delay ", "leave ", "save ", "do ", "change ", "kick ", "put ", "carry ", "roll ", "slide ",
    ].sorted { $0.count > $1.count }
    /// Verbs that mean "a day later" when no day is said ("postpone number 2", "snooze it").
    private static let laterVerbs: Set<String> = ["push back ", "postpone ", "put off ", "defer ", "snooze ", "delay ", "bump "]

    private static let undoPhrases: Set<String> = [
        "move it back", "move that back", "move them back", "move those back", "undo the move", "undo that move",
        "undo moving it", "undo moving that", "put it back where it was", "put that back where it was",
        "put them back where they were", "change it back", "change that back", "change them back",
        "never mind the move", "don't move it", "dont move it", "don't move that", "dont move that",
    ]

    /// Words in front of the day that don't change it: "to", "till", "back to", "off till".
    private static let dayLeads = [
        "to ", "till ", "til ", "until ", "for ", "on ", "by ", "back to ", "back till ", "back until ", "back ",
        "forward to ", "forward ", "over to ", "over till ", "over ", "out to ", "off till ", "off until ",
        "off to ", "off ", "onto ", "into ",
    ].sorted { $0.count > $1.count }
    /// Words at the end of the name that belong to the verb: "push number 2 back", "put it off".
    private static let nameTails = [" back", " forward", " off", " out", " over", " on", " along", " to", " till",
                                    " until", " for", " by", " again"]

    private static func stripLeads(_ raw: String) -> String {
        var text = raw
        var trimmed = true
        while trimmed {
            trimmed = false
            for lead in dayLeads where text.hasPrefix(lead) {
                text = String(text.dropFirst(lead.count)); trimmed = true; break
            }
            if text == "back" || text == "off" || text == "forward" { return "" }
        }
        return text
    }

    private static let weekdays: [String: Int] = [
        "sunday": 1, "sun": 1, "monday": 2, "mon": 2, "tuesday": 3, "tue": 3, "tues": 3, "wednesday": 4, "wed": 4,
        "thursday": 5, "thu": 5, "thur": 5, "thurs": 5, "friday": 6, "fri": 6, "saturday": 7, "sat": 7,
    ]
    private static let months: [String: Int] = [
        "january": 1, "jan": 1, "february": 2, "feb": 2, "march": 3, "mar": 3, "april": 4, "apr": 4, "may": 5,
        "june": 6, "jun": 6, "july": 7, "jul": 7, "august": 8, "aug": 8, "september": 9, "sep": 9, "sept": 9,
        "october": 10, "oct": 10, "november": 11, "nov": 11, "december": 12, "dec": 12,
    ]
    private static let counts: [String: Int] = [
        "a": 1, "an": 1, "one": 1, "another": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "a couple of": 2, "a couple": 2, "couple of": 2, "a few": 3,
    ]

    private static let timeRegex = try? NSRegularExpression(
        pattern: #"^(?:(.*?) )?(at )?(noon|midday|(\d{1,2})(?::(\d{2}))? ?(am|pm)?)$"#)
    private static let laterRegex = try? NSRegularExpression(
        pattern: #"^(in )?(a couple of|a couple|couple of|a few|another|\d{1,3}|a|an|one|two|three|four|five|six|seven|eight|nine|ten)(?: more)? (days?|weeks?|fortnight)( later|'s time| time| from now)?$"#)
    private static let dayMonthRegex = try? NSRegularExpression(pattern: #"^(\d{1,2})(?:st|nd|rd|th)?(?: of)? ([a-z]+)$"#)
    private static let monthDayRegex = try? NSRegularExpression(pattern: #"^([a-z]+) (?:the )?(\d{1,2})(?:st|nd|rd|th)?$"#)
    private static let ordinalRegex = try? NSRegularExpression(pattern: #"^(\d{1,2})(?:st|nd|rd|th)$"#)

    private static func groups(_ regex: NSRegularExpression?, _ text: String) -> [String]? {
        guard let regex, let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            guard let range = Range(match.range(at: index), in: text) else { return "" }
            return String(text[range])
        }
    }

    /// "tomorrow at 3pm" → ("tomorrow", 15:00); "5pm" → ("", 17:00); "friday" → ("friday", nil).
    private static func splitTime(_ text: String) -> (rest: String, hour: Int?, minute: Int) {
        guard let g = groups(timeRegex, text) else { return (text, nil, 0) }
        let rest = g[1], hasAt = !g[2].isEmpty, whole = g[3], minutes = g[5], half = g[6]
        if whole == "noon" || whole == "midday" { return (rest, 12, 0) }
        // "december 5" or "in 3" aren't times: a time needs "at", a colon, or am/pm.
        guard hasAt || !minutes.isEmpty || !half.isEmpty, var hour = Int(g[4]) else { return (text, nil, 0) }
        let minute = Int(minutes) ?? 0
        guard hour <= 23, minute <= 59 else { return (text, nil, 0) }
        if half == "pm", hour < 12 { hour += 12 }
        if half == "am", hour == 12 { hour = 0 }
        if half.isEmpty, (1...6).contains(hour) { hour += 12 }
        return (rest, hour, minute)
    }

    /// A day said in words, from the start of today.
    private static func target(_ raw: String, now: Date) -> Target? {
        var text = raw
        let today = Day.start(now)
        if ["today", "tonight", "this evening", "this afternoon", "this morning", "later", "later today",
            "later on", "this arvo"].contains(text) { return .day(today) }
        if ["tomorrow", "tomorrow morning", "tomorrow night", "tomorrow evening", "tomorrow afternoon",
            "tomorrow arvo", "tmrw", "tmr"].contains(text) { return .day(Day.adding(1, to: today)) }
        if text.hasPrefix("the ") { text = String(text.dropFirst(4)) }
        if ["day after tomorrow", "day after"].contains(text) { return .day(Day.adding(2, to: today)) }
        if ["weekend", "this weekend", "next weekend", "saturday morning"].contains(text) {
            let weekday = Day.weekday(today)
            if weekday == 7 || weekday == 1 { return .day(today) }
            return .day(Day.adding(7 - weekday, to: today))
        }
        if ["next week", "start of next week", "beginning of next week"].contains(text) {
            return .day(Day.adding(7, to: Day.startOfWeek(today)))
        }
        if ["week after next", "week after"].contains(text) { return .day(Day.adding(14, to: Day.startOfWeek(today))) }
        if ["next month", "start of next month", "beginning of next month"].contains(text) {
            var parts = Day.calendar.dateComponents([.year, .month], from: today)
            parts.month = (parts.month ?? 1) + 1
            parts.day = 1
            guard let first = Day.calendar.date(from: parts) else { return nil }
            return Target.day(Day.start(first))
        }
        var name = text
        for lead in ["next ", "this ", "coming ", "this coming "] where name.hasPrefix(lead) { name = String(name.dropFirst(lead.count)) }
        for tail in [" morning", " afternoon", " evening", " night", " arvo"] where name.hasSuffix(tail) { name = String(name.dropLast(tail.count)) }
        if let weekday = weekdays[name] {
            let diff = (weekday - Day.weekday(today) + 7) % 7
            return .day(Day.adding(diff == 0 ? 7 : diff, to: today))
        }
        if let g = groups(laterRegex, text) {
            let number = Int(g[2]) ?? counts[g[2]] ?? 0
            let unit = g[3]
            let days = number * (unit.hasPrefix("week") ? 7 : unit == "fortnight" ? 14 : 1)
            guard days > 0, days <= 366 else { return nil }
            let fromToday = !g[1].isEmpty || ["'s time", " time", " from now"].contains(g[4])
            return fromToday ? .day(Day.adding(days, to: today)) : .later(days)
        }
        if text == "fortnight" || text == "a fortnight" { return .later(14) }
        if let g = groups(dayMonthRegex, text), let day = Int(g[1]), let month = months[g[2]] { return date(day, month: month, now: now) }
        if let g = groups(monthDayRegex, text), let month = months[g[1]], let day = Int(g[2]) { return date(day, month: month, now: now) }
        if let g = groups(ordinalRegex, text), let day = Int(g[1]) { return date(day, month: nil, now: now) }
        return nil
    }

    /// "the 5th" (this month, or next if it's gone) or "12 December" (this year, or next if it's gone).
    private static func date(_ day: Int, month: Int?, now: Date) -> Target? {
        let calendar = Day.calendar
        let today = Day.start(now)
        func make(year: Int, month: Int) -> Date? {
            guard let made = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                  calendar.component(.day, from: made) == day else { return nil }
            return Day.start(made)
        }
        let parts = calendar.dateComponents([.year, .month], from: today)
        let year = parts.year ?? 2026, thisMonth = parts.month ?? 1
        if let month {
            guard let first = make(year: year, month: month) else { return nil }
            if first >= today { return .day(first) }
            guard let later = make(year: year + 1, month: month) else { return nil }
            return Target.day(later)
        }
        if let first = make(year: year, month: thisMonth), first >= today { return .day(first) }
        let next = thisMonth == 12 ? (year + 1, 1) : (year, thisMonth + 1)
        guard let later = make(year: next.0, month: next.1) else { return nil }
        return Target.day(later)
    }

    /// The day (and time) in the words after the name, or nil when they aren't a day.
    static func plan(_ raw: String, now: Date = Date()) -> Plan? {
        let text = stripLeads(raw)
        guard !text.isEmpty else { return nil }
        let (rest, hour, minute) = splitTime(text)
        if let hour {
            let day = stripLeads(rest)
            if day.isEmpty { return Plan(target: .sameDay, hour: hour, minute: minute) }
            guard let found = target(day, now: now) else { return nil }
            return Plan(target: found, hour: hour, minute: minute)
        }
        guard let found = target(text, now: now) else { return nil }
        return Plan(target: found, hour: nil)
    }

    // MARK: Picking what to move

    private enum Pick {
        case entries([Entry])
        case reply(String)
    }

    private static let allWords: Set<String> = [
        "everything", "all", "all of them", "them all", "lot", "all of it", "everything on list", "all of those",
        "everything due today", "everything else", "all the rest", "rest", "rest of them", "whole lot",
    ]
    private static let overdueWords: Set<String> = [
        "everything overdue", "all overdue ones", "overdue ones", "everything that's overdue", "everything thats overdue",
        "all overdue", "overdue stuff", "overdue", "overdue things", "late ones", "all late ones", "everything late",
        "all overdue things", "all overdue stuff",
    ]
    private static let onePronouns: Set<String> = ["it", "that", "this", "that one", "this one", "one"]
    private static let groupPronouns: Set<String> = ["them", "those", "these", "both", "both of them", "them both", "those ones"]

    /// True when the entry is still open in Tasks or Reminders.
    private static func isOpen(_ entry: Entry) -> Bool {
        switch entry.origin {
        case .task(let id): return AppStore.shared.data.tasks.contains { $0.id == id && !$0.isDone }
        case .reminder(let id): return RemindersStore.shared.pending.contains { $0.id == id }
        }
    }

    /// The things moved last (still open), as they are in the list now.
    private static func recentlyMoved(in list: [Entry]) -> [Entry] {
        guard Date().timeIntervalSince(movedAt) < ChatCopyDue.listLife else { return [] }
        let origins = lastMoved.map { $0.after.origin }
        return list.filter { origins.contains($0.origin) && isOpen($0) }
    }

    /// Which of the things Joey read out the words mean; nil when they don't mean any of them.
    private static func pick(_ raw: String, from list: [Entry]) -> Pick? {
        var said = raw
        var trimmed = true
        while trimmed {
            trimmed = false
            for tail in nameTails where said.hasSuffix(tail) {
                said = String(said.dropLast(tail.count)); trimmed = true
            }
        }
        let name = ChatCopyTick.clean(said)
        guard !said.isEmpty, !name.isEmpty else { return nil }
        let open = list.filter(isOpen)
        let doneAlready = "Everything I read out is done already."

        if allWords.contains(name) || allWords.contains(said) {
            return open.isEmpty ? .reply(doneAlready) : .entries(open)
        }
        if overdueWords.contains(name) || overdueWords.contains(said) {
            let late = open.filter(\.overdue)
            return late.isEmpty ? .reply("Nothing I read out is overdue now.") : .entries(late)
        }
        if onePronouns.contains(said) || onePronouns.contains(name) {
            let recent = recentlyMoved(in: list)
            if recent.count == 1 { return .entries(recent) }
            if open.count == 1 { return .entries(open) }
            return open.isEmpty ? .reply(doneAlready) : .reply("Which one? Say its number, from 1 to \(list.count). I haven't moved anything yet.")
        }
        if groupPronouns.contains(said) || groupPronouns.contains(name) {
            let recent = recentlyMoved(in: list)
            if !recent.isEmpty { return .entries(recent) }
            if !open.isEmpty, open.count <= 2 { return .entries(open) }
            return open.isEmpty ? .reply(doneAlready) : .reply("Which ones? Say their numbers, like \u{201C}move 1 and 2 to tomorrow\u{201D}. I haven't moved anything yet.")
        }

        // The whole name first (so "fish and chips" stays one), then each part of "2 and 3" or "the dentist and the essay".
        let parts = name
            .replacingOccurrences(of: ", and ", with: ", ")
            .replacingOccurrences(of: " and ", with: ", ")
            .replacingOccurrences(of: " & ", with: ", ")
            .components(separatedBy: ", ")
            .map { ChatCopyTick.clean($0) }
            .filter { !$0.isEmpty }
        let tries: [[String]] = parts.count > 1 ? [[name], parts] : [[name]]
        for names in tries {
            guard names.count <= 8 else { continue }
            var picked: [Entry] = []
            var already: [String] = []
            var failed = false
            for part in names {
                if let spot = ChatCopyTick.place(part) {
                    let index = spot < 0 ? list.count - 1 : spot
                    guard list.indices.contains(index) else {
                        return .reply("I read out \(list.count). Say a number from 1 to \(list.count).")
                    }
                    let entry = list[index]
                    if !isOpen(entry) { already.append(entry.title) } else if !picked.contains(entry) { picked.append(entry) }
                    continue
                }
                let ranked = open
                    .map { (entry: $0, score: ChatCopyTick.score($0.title, part)) }
                    .filter { $0.score >= 1 }
                guard let best = ranked.map({ $0.score }).max() else { failed = true; break }
                let top = ranked.filter { $0.score == best }.map { $0.entry }
                if Set(top.map { ChatCopyTick.clean($0.title) }).count > 1 {
                    return .reply("Which one did you mean: \(spoken(top.prefix(3).map(\.title), joiner: "or"))? I haven't moved anything yet.")
                }
                if !picked.contains(top[0]) { picked.append(top[0]) }
            }
            if failed { continue }
            if picked.isEmpty, !already.isEmpty { return .reply("\(spoken(already, joiner: "and")) is done already.") }
            if !picked.isEmpty { return .entries(picked) }
        }
        return nil
    }

    // MARK: Answering

    /// Joey's instant answer, or nil when the request isn't one of these (or a switch is off).
    static func instant(_ raw: String) async -> String? {
        guard isOn, ChatCopyDue.isOn else { return nil }
        let text = clean(raw)
        guard !text.isEmpty else { return nil }
        if undoPhrases.contains(text) {
            guard !lastMoved.isEmpty, Date().timeIntervalSince(movedAt) < undoLife else { return nil }
            return await moveBack()
        }
        guard let list = ChatCopyDue.freshEntries, !list.isEmpty else { return nil }

        // Find the verb, or "number 2 can wait till Friday".
        var body: String
        var verb = ""
        if let range = text.range(of: " can wait") {
            body = String(text[..<range.lowerBound]) + " " + String(text[range.upperBound...])
            body = body.trimmingCharacters(in: .whitespaces)
            verb = "can wait "
        } else if let found = verbs.first(where: { text.hasPrefix($0) }) {
            verb = found
            body = String(text.dropFirst(found.count))
        } else {
            return nil
        }
        guard !body.isEmpty else { return nil }
        // "put" only as in "put the dentist off till Friday".
        if verb == "put ", !(" " + body + " ").contains(" off ") { return nil }

        let needsReminders = list.contains { if case .reminder = $0.origin { return true } else { return false } }
        if needsReminders, RemindersStore.shared.access == .granted { await RemindersStore.shared.load() }

        // Try the longest day phrase first: "number 2 | to next friday" before "number 2 to next | friday".
        let words = body.split(separator: " ").map(String.init)
        let now = Date()
        var chosen: (pick: Pick, plan: Plan)?
        if words.count > 1 {
            for split in 1..<words.count {
                let right = words[split...].joined(separator: " ")
                guard let said = Self.plan(right, now: now) else { continue }
                let left = words[..<split].joined(separator: " ")
                if let found = pick(left, from: list) { chosen = (pick: found, plan: said); break }
            }
        }
        // "push number 2 back", "postpone it", "the dentist can wait": a day later.
        if chosen == nil, laterVerbs.contains(verb) || verb == "can wait " || body.hasSuffix(" back") {
            if let found = pick(body, from: list) { chosen = (pick: found, plan: Plan(target: .later(1), hour: nil)) }
        }
        guard let chosen else { return nil }
        switch chosen.pick {
        case .reply(let reply): return reply
        case .entries(let entries): return move(entries, chosen.plan, list: list, now: now)
        }
    }

    private static func isReminder(_ entry: Entry) -> Bool {
        if case .reminder = entry.origin { return true }
        return false
    }

    /// The new due date (and whether it has a time) for one thing.
    private static func newDue(_ entry: Entry, _ plan: Plan, now: Date) -> (due: Date, hasTime: Bool)? {
        let today = Day.start(now)
        let current = Day.start(entry.due)
        // An overdue one counts from today, so "push it back a day" lands tomorrow, not still in the past.
        let from = entry.overdue ? max(today, current) : current
        let day: Date
        switch plan.target {
        case .day(let date): day = date
        case .later(let days): day = Day.adding(days, to: from)
        case .sameDay: day = from
        }
        let calendar = Day.calendar
        if isReminder(entry) {
            if let hour = plan.hour {
                guard let at = calendar.date(bySettingHour: hour, minute: plan.minute, second: 0, of: day) else { return nil }
                return (due: at, hasTime: true)
            }
            if entry.hasTime {
                let parts = calendar.dateComponents([.hour, .minute], from: entry.due)
                guard let at = calendar.date(bySettingHour: parts.hour ?? 9, minute: parts.minute ?? 0, second: 0, of: day) else { return nil }
                return (due: at, hasTime: true)
            }
            return (due: day, hasTime: false)
        }
        // Tasks only have a day; keep whatever time of day the Tasks screen stored with it.
        return (due: day.addingTimeInterval(entry.due.timeIntervalSince(current)), hasTime: false)
    }

    private static func isLate(_ due: Date, hasTime: Bool, now: Date) -> Bool {
        hasTime ? due < now : Day.start(due) < Day.start(now)
    }

    /// Changes the due date in Tasks or Reminders; false when it couldn't.
    private static func apply(_ entry: Entry, due: Date, hasTime: Bool) -> Bool {
        switch entry.origin {
        case .task(let id):
            guard var task = AppStore.shared.data.tasks.first(where: { $0.id == id && !$0.isDone }) else { return false }
            task.due = due
            AppStore.shared.saveTask(task)
            return true
        case .reminder(let id):
            let store = RemindersStore.shared
            guard store.joeyMayUse, store.access == .granted,
                  let item = store.pending.first(where: { $0.id == id }) else { return false }
            return store.update(item, title: item.title, listID: item.listID, due: due, hasTime: hasTime,
                                priority: item.priority, notes: item.notes)
        }
    }

    /// "tomorrow", "Friday at 3:00 pm", "12 Dec".
    private static func when(_ date: Date, hasTime: Bool) -> String {
        let day = Day.relativePhrase(date)
        return hasTime ? "\(day) at \(date.formatted(date: .omitted, time: .shortened))" : day
    }

    private static func move(_ entries: [Entry], _ plan: Plan, list: [Entry], now: Date) -> String {
        if plan.target == .sameDay, plan.hour != nil, !entries.contains(where: isReminder) {
            return "Tasks only have a day, not a time. Say a day instead, like \u{201C}move it to tomorrow\u{201D}."
        }
        var moved: [(before: Entry, after: Entry)] = []
        var same: [Entry] = []
        var failed: [Entry] = []
        for entry in entries {
            guard let result = newDue(entry, plan, now: now) else { failed.append(entry); continue }
            let due = result.due, hasTime = result.hasTime
            if due == entry.due, hasTime == entry.hasTime { same.append(entry); continue }
            guard apply(entry, due: due, hasTime: hasTime) else { failed.append(entry); continue }
            var after = entry
            after.due = due
            after.hasTime = hasTime
            after.overdue = isLate(due, hasTime: hasTime, now: now)
            ChatCopyDue.noteMoved(after)
            moved.append((entry, after))
        }

        guard !moved.isEmpty else {
            if !same.isEmpty {
                return "\(spoken(same.map(\.title), joiner: "and")) is already due \(when(same[0].due, hasTime: same[0].hasTime))."
            }
            return "I couldn't move that just now. Try again on the Tasks or Reminders screen."
        }
        lastMoved = moved
        movedAt = Date()

        // "Moved A and B to Friday." or "Moved A to Monday and B to Tuesday."
        var byDay: [(phrase: String, titles: [String])] = []
        for pair in moved {
            let phrase = when(pair.after.due, hasTime: pair.after.hasTime)
            if let index = byDay.firstIndex(where: { $0.phrase == phrase }) {
                byDay[index].titles.append(pair.after.title)
            } else {
                byDay.append((phrase: phrase, titles: [pair.after.title]))
            }
        }
        var answer = "Moved " + spoken(byDay.map { "\(spoken($0.titles, joiner: "and")) to \($0.phrase)" }, joiner: "and") + "."
        if plan.hour != nil, moved.contains(where: { !isReminder($0.after) }) {
            answer += " Tasks only keep the day, so the time is just on the reminders."
        }
        if !same.isEmpty { answer += " \(spoken(same.map(\.title), joiner: "and")) was already due then." }
        if !failed.isEmpty { answer += " I couldn't move \(spoken(failed.map(\.title), joiner: "or")); try the Tasks or Reminders screen." }

        // What that leaves for today, when Joey had read out today's list.
        let fresh = ChatCopyDue.freshEntries ?? list
        let tomorrow = Day.adding(1, to: Day.start(now))
        switch ChatCopyDue.lastSaid {
        case .today:
            let left = fresh.filter { isOpen($0) && ($0.overdue || $0.due < tomorrow) }.count
            answer += left == 0 ? " That's today clear." : " \(left) left for today."
        case .overdue:
            let left = fresh.filter { isOpen($0) && $0.overdue }.count
            answer += left == 0 ? " Nothing overdue now." : " \(left) still overdue."
        default:
            break
        }
        answer += hint()
        return answer
    }

    /// A short hint under the first few moves.
    private static func hint() -> String {
        let shown = UserDefaults.standard.integer(forKey: hintsKey)
        guard shown < 3 else { return "" }
        UserDefaults.standard.set(shown + 1, forKey: hintsKey)
        return " Say \u{201C}move it back\u{201D} to undo."
    }

    /// "Move it back": puts the old dates back on the last things moved.
    private static func moveBack() async -> String {
        let pairs = lastMoved
        lastMoved = []
        movedAt = .distantPast
        if pairs.contains(where: { isReminder($0.before) }), RemindersStore.shared.access == .granted {
            await RemindersStore.shared.load()
        }
        var back: [Entry] = []
        for pair in pairs {
            guard apply(pair.after, due: pair.before.due, hasTime: pair.before.hasTime) else { continue }
            var restored = pair.before
            restored.overdue = isLate(restored.due, hasTime: restored.hasTime, now: Date())
            ChatCopyDue.noteMoved(restored)
            back.append(restored)
        }
        guard !back.isEmpty else { return "I couldn't move that back. It may have changed on the Tasks or Reminders screen." }
        let phrases = Set(back.map { when($0.due, hasTime: $0.hasTime) })
        if phrases.count == 1, let phrase = phrases.first {
            return "Moved \(spoken(back.map(\.title), joiner: "and")) back to \(phrase)."
        }
        return "Put \(spoken(back.map(\.title), joiner: "and")) back on their old days."
    }

    private static func spoken(_ titles: [String], joiner: String) -> String {
        let clean = titles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard clean.count > 1 else { return clean.first ?? "" }
        return clean.dropLast().joined(separator: ", ") + " \(joiner) " + (clean.last ?? "")
    }
}

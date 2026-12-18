import Foundation

/// Ask Joey "what's due today?" (daily feature, 29 Nov, next on Joey's list ideas after "read my lists"):
/// Joey answers straight away with everything due today and anything overdue, from both the Tasks
/// screen and Apple Reminders, as one numbered list (overdue first, then by time). Because the lines
/// are numbered, the "Copy list" buttons show under the answer, and for 30 minutes after,
/// "tick off number 2" or "done with the first one" ticks that one off, wherever it lives.
///
/// Words it understands (with or without "Joey", "please", "can you", "tell me"):
/// - "what's due today?", "what's due?", "what have I got due today?", "is anything due today?"
/// - "what's overdue?", "is anything overdue?", "anything late?"
/// - "what's due tomorrow?", "what's due this week?", "what have I got due soon?"
/// - "what reminders are due today?" (Reminders only), "what tasks are due tomorrow?" (Tasks only)
/// - afterwards: "tick off number 2", "done number 2", "I did the first one", "number 3 is done",
///   "tick off the dentist", "tick it off" (when one is left), and "put it back" to undo (10 minutes)
///
/// It's one of Joey's instant commands (JoeyFast, no AI call). Tasks come from AppStore (synced like
/// every tick on the Tasks screen); Reminders only while "Let Joey use Reminders" is on (on the
/// Reminders screen), through RemindersStore, so ticks sync to the iPhone the way Reminders always
/// does. Nothing new is sent anywhere. Texted requests (TextLink) never come here.
/// Switch in Settings, Joey, "Memory and conversation": "Ask Joey \u{201C}what\u{2019}s due today?\u{201D}"
/// (UserDefaults joey.chatCopy.due, on).
@MainActor
enum ChatCopyDue {
    nonisolated static let key = "joey.chatCopy.due"
    /// How many times the "say tick off number 1" hint has been added (shown the first 3 times).
    nonisolated static let hintsKey = "joey.chatCopy.due.hints"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// How long "tick off number 2" still means the list Joey just read out.
    static let listLife: TimeInterval = 30 * 60
    /// How long "put it back" can take back the last tick.
    static let undoLife: TimeInterval = 10 * 60
    /// More lines than this are cut, with "…and 4 more" after them.
    static let maxLines = 30

    enum When: Equatable { case today, overdue, tomorrow, week }
    enum Source: Equatable { case both, tasks, reminders }

    struct Ask: Equatable {
        var when: When
        var source: Source
    }

    /// One thing that's due, from the Tasks screen or from Reminders.
    struct Entry: Equatable {
        enum Origin: Equatable {
            case task(UUID)
            case reminder(String)
        }
        var origin: Origin
        var title: String
        var due: Date
        var hasTime: Bool
        var place: String
        var overdue: Bool
    }

    /// What Joey read out last, in the order he said it.
    private static var lastEntries: [Entry] = []
    private static var lastWhen: When = .today
    private static var lastAt: Date = .distantPast
    private static var lastTicked: [Entry] = []
    private static var tickedAt: Date = .distantPast

    // MARK: Understanding the request

    /// The request in plain lowercase words, with friendly words at the start and end taken off.
    private static func clean(_ raw: String) -> String {
        var text = raw.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: #"[^a-z0-9' ]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        var trimmed = true
        while trimmed {
            trimmed = false
            for lead in ["hey joey ", "joey ", "hey jarvis ", "jarvis ", "please ", "can you ", "could you ",
                         "would you ", "will you ", "ok ", "okay ", "just ", "now ", "so ", "and ", "yep ", "yeah ",
                         "right ", "also ", "tell me ", "read me ", "read out ", "show me "] where text.hasPrefix(lead) {
                text = String(text.dropFirst(lead.count)); trimmed = true
            }
            for tail in [" please", " for me", " thanks", " thank you", " joey", " now", " then", " in reminders",
                         " on my lists", " on my list", " in my tasks", " on my tasks"] where text.hasSuffix(tail) {
                text = String(text.dropLast(tail.count)); trimmed = true
            }
        }
        return text
            .replacingOccurrences(of: " for today", with: " today")
            .replacingOccurrences(of: " by today", with: " today")
            .replacingOccurrences(of: " for tomorrow", with: " tomorrow")
            .replacingOccurrences(of: " by tomorrow", with: " tomorrow")
            .replacingOccurrences(of: " for this week", with: " this week")
    }

    /// "what's due today", "what reminders are due tomorrow", "is anything overdue", "anything due this week".
    private static let pattern = #"^(?:what(?:'s|s| is| are)?|what have i got|what've i got|whatve i got|what do i have|what have i|have i got anything|do i have anything|is anything|is there anything|anything|any)(?: (reminders|tasks|things|stuff|jobs))?(?: (?:that )?(?:is|are|i have|have i got|i've got|ive got))?(?: still)? (due|overdue|late)(?: (today|tomorrow|this week|in the next week|over the next week|this weekend|soon))?$"#
    private static let regex = try? NSRegularExpression(pattern: pattern)

    /// Works out what's asked for; nil for anything else.
    static func ask(in raw: String) -> Ask? {
        let text = clean(raw)
        guard !text.isEmpty, let regex,
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        func group(_ index: Int) -> String {
            guard let range = Range(match.range(at: index), in: text) else { return "" }
            return String(text[range])
        }
        let noun = group(1), word = group(2), day = group(3)
        let source: Source = noun == "reminders" ? .reminders : noun == "tasks" ? .tasks : .both
        let when: When
        if word == "overdue" || word == "late" {
            when = .overdue
        } else if day == "tomorrow" {
            when = .tomorrow
        } else if ["this week", "in the next week", "over the next week", "this weekend", "soon"].contains(day) {
            when = .week
        } else {
            when = .today
        }
        return Ask(when: when, source: source)
    }

    private static let tickStarts = [
        "tick off ", "check off ", "cross off ", "mark off ", "tick ", "i've done ", "ive done ", "i have done ",
        "i did ", "did ", "done with ", "i'm done with ", "im done with ", "i've finished ", "ive finished ",
        "i finished ", "finished ", "done ", "complete ", "completed ", "mark ",
    ].sorted { $0.count > $1.count }
    private static let tickEnds = [" off", " as done", " as complete", " as finished", " is done", "'s done",
                                   " are done", " is finished", " done", " finished"]
        .sorted { $0.count > $1.count }
    private static let pronouns: Set<String> = ["it", "that", "them", "this", "that one", "this one"]
    private static let undoPhrases: Set<String> = [
        "put it back", "put that back", "put them back", "untick that", "untick it", "untick them",
        "uncheck that", "uncheck it", "uncheck them", "that's not done", "thats not done", "it's not done",
        "its not done", "undo that tick", "undo the tick",
    ]

    /// The names or numbers in "tick off number 2", "done with the first one", "number 3 is done";
    /// an empty array for "tick it off"; nil when it isn't a tick at all.
    static func tickNames(_ text: String) -> [String]? {
        var body = text
        let start = tickStarts.first { text.hasPrefix($0) }
        if let start { body = String(text.dropFirst(start.count)) }
        var ended = false
        for end in tickEnds where body.hasSuffix(end) {
            body = String(body.dropLast(end.count)); ended = true; break
        }
        guard start != nil || ended else { return nil }
        // "mark …" needs "as done" after it; "number 3 is done" on its own only works with a number.
        if start == "mark ", !ended { return nil }
        let whole = ChatCopyTick.clean(body)
        if start == nil, ChatCopyTick.place(whole) == nil { return nil }
        if pronouns.contains(whole) || pronouns.contains(body) { return [] }
        let parts = whole
            .replacingOccurrences(of: ", and ", with: ", ")
            .replacingOccurrences(of: " and ", with: ", ")
            .replacingOccurrences(of: " & ", with: ", ")
            .components(separatedBy: ", ")
            .map { ChatCopyTick.clean($0) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty, parts.count <= 8 else { return nil }
        return parts
    }

    // MARK: Answering

    /// Joey's instant answer, or nil when the request isn't one of these (or the switch is off).
    static func instant(_ raw: String) async -> String? {
        guard isOn else { return nil }
        if let reply = await followUp(clean(raw)) { return reply }
        guard let ask = ask(in: raw) else { return nil }
        return await answer(ask)
    }

    /// True while "tick off number 2" means the list Joey read here, and not a Reminders list read since.
    private static var listIsFresh: Bool {
        guard !lastEntries.isEmpty, Date().timeIntervalSince(lastAt) < listLife else { return false }
        if let read = ChatCopyTick.readListAt, read > lastAt { return false }
        return true
    }

    // MARK: For "move number 2 to tomorrow" (Views/Joey/ChatCopyMove.swift)

    /// What Joey read out last, in order, while "number 2" still means it; nil once it's stale.
    static var freshEntries: [Entry]? { listIsFresh ? lastEntries : nil }
    /// Which day the list was for ("today", "tomorrow"…), so a move can say what's left.
    static var lastSaid: When { lastWhen }

    /// The morning list the Spoken greeting just read out (TapIn/SpokenDueFollowUp.swift), so
    /// "tick off number 2" and "move number 1 to tomorrow" work without asking "what's due today?" first.
    static func adoptSpokenList(_ entries: [Entry]) {
        guard isOn, !entries.isEmpty else { return }
        lastEntries = Array(entries.prefix(maxLines))
        lastWhen = .today
        lastAt = Date()
    }

    /// Tomorrow's list the Spoken greeting just read out in the evening (TapIn/SpokenTomorrow.swift), so
    /// "tick off number 2" and "move number 1 to today" work without asking "what's on tomorrow?" first.
    /// An empty list still counts, so "add milk for tomorrow" works after "Nothing on for tomorrow yet."
    static func adoptSpokenTomorrow(_ entries: [Entry]) {
        guard isOn else { return }
        lastEntries = Array(entries.prefix(maxLines))
        lastWhen = .tomorrow
        lastAt = Date()
    }

    /// Keeps a moved thing's new date in the list (so "number 2" still means it) and keeps the list fresh.
    static func noteMoved(_ entry: Entry) {
        if let index = lastEntries.firstIndex(where: { $0.origin == entry.origin }) { lastEntries[index] = entry }
        lastAt = Date()
    }

    // MARK: For "what's on tomorrow?" (Views/Joey/ChatCopyTomorrow.swift)

    /// Tomorrow's numbered list, as "what's due tomorrow?" says it, remembered so "tick off number 2" and
    /// "move number 2 to today" work straight after; also how many lines it has.
    static func tomorrowAnswer() async -> (text: String, count: Int) {
        lastEntries = []
        let text = await answer(Ask(when: .tomorrow, source: .both))
        lastWhen = .tomorrow
        lastAt = Date()
        return (text, lastEntries.count)
    }

    /// Something just added for tomorrow joins the end of the list, so "number 4" means it.
    static func noteAdded(_ entry: Entry) {
        if lastWhen != .tomorrow { lastEntries = [] }
        if !lastEntries.contains(where: { $0.origin == entry.origin }), lastEntries.count < maxLines { lastEntries.append(entry) }
        lastWhen = .tomorrow
        lastAt = Date()
    }

    /// Something taken back off tomorrow's list leaves the remembered list too.
    static func noteRemoved(_ origin: Entry.Origin) {
        lastEntries.removeAll { $0.origin == origin }
        lastAt = Date()
    }

    /// Everything that fits the request, overdue first, then soonest first.
    private static func collect(_ ask: Ask) async -> (items: [Entry], problem: String?) {
        var found: [Entry] = []
        var problem: String?
        let today = Day.start(Date())
        let tomorrow = Day.adding(1, to: today)
        func fits(_ due: Date, overdue: Bool) -> Bool {
            switch ask.when {
            case .overdue: return overdue
            case .tomorrow: return Day.isSameDay(due, tomorrow)
            case .today: return overdue || due < tomorrow
            case .week: return overdue || due < Day.adding(7, to: today)
            }
        }

        if ask.source != .reminders {
            for task in AppStore.shared.data.tasks where !task.isDone {
                guard let due = task.due, fits(due, overdue: task.isOverdue) else { continue }
                found.append(Entry(origin: .task(task.id), title: task.title, due: due, hasTime: false,
                                   place: "Tasks", overdue: task.isOverdue))
            }
        }
        if ask.source != .tasks {
            let store = RemindersStore.shared
            if !store.joeyMayUse {
                if ask.source == .reminders {
                    problem = "I'm not allowed to use Reminders yet. Turn on \u{201C}Let Joey use Reminders\u{201D} on the Reminders screen, then ask again."
                }
            } else {
                if store.access == .notAsked { await store.requestAccess() }
                if store.access == .granted {
                    await store.load()
                    for item in store.pending {
                        guard let due = item.due, fits(due, overdue: item.isOverdue) else { continue }
                        found.append(Entry(origin: .reminder(item.id), title: item.title, due: due, hasTime: item.hasTime,
                                           place: item.listName.isEmpty ? "Reminders" : item.listName,
                                           overdue: item.isOverdue))
                    }
                } else if ask.source == .reminders {
                    problem = "Life Dashboard can't see Reminders. Allow it in System Settings, Privacy & Security, Reminders, then ask again."
                }
            }
        }
        found.sort { a, b in
            if a.overdue != b.overdue { return a.overdue }
            let first = a.hasTime ? a.due : Day.start(a.due)
            let second = b.hasTime ? b.due : Day.start(b.due)
            if first != second { return first < second }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
        return (found, problem)
    }

    /// "today", "tomorrow", "in the next 7 days" for the middle of a sentence.
    private static func phrase(_ when: When) -> String {
        switch when {
        case .today, .overdue: return "today"
        case .tomorrow: return "tomorrow"
        case .week: return "in the next 7 days"
        }
    }

    /// One numbered line: "2. Pay rent (Bills, 5:00 pm)", "1. Call the dentist (Errands, overdue since yesterday)".
    private static func line(_ number: Int, _ entry: Entry, when: When) -> String {
        let time = entry.due.formatted(date: .omitted, time: .shortened)
        var extra = ""
        if entry.overdue {
            extra = Day.isSameDay(entry.due, Date()) ? "overdue since \(time)" : "overdue since \(Day.relativePhrase(entry.due))"
        } else if when == .week {
            extra = Day.relativeLabel(entry.due) + (entry.hasTime ? ", \(time)" : "")
        } else if entry.hasTime {
            extra = time
        }
        let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(number). \(title) (\(entry.place)\(extra.isEmpty ? "" : ", \(extra)"))"
    }

    private static func answer(_ ask: Ask) async -> String {
        let (items, problem) = await collect(ask)
        if items.isEmpty, let problem { return problem }
        let noun: (Int) -> String = { count in
            switch ask.source {
            case .both: return count == 1 ? "thing" : "things"
            case .tasks: return count == 1 ? "task" : "tasks"
            case .reminders: return count == 1 ? "reminder" : "reminders"
            }
        }
        guard !items.isEmpty else {
            lastEntries = []
            switch ask.when {
            case .today: return "Nothing's due today, and nothing's overdue."
            case .overdue: return "Nothing's overdue. You're all caught up."
            case .tomorrow: return "Nothing's due tomorrow."
            case .week: return "Nothing's due in the next 7 days, and nothing's overdue."
            }
        }

        let shown = Array(items.prefix(maxLines))
        lastEntries = shown
        lastWhen = ask.when
        lastAt = Date()

        let overdue = items.filter(\.overdue).count
        var head: String
        switch ask.when {
        case .overdue:
            head = "\(items.count) \(noun(items.count)) overdue"
        case .tomorrow:
            head = "\(items.count) \(noun(items.count)) due tomorrow"
        case .today, .week:
            head = "\(items.count) \(noun(items.count)) due \(phrase(ask.when))"
            if overdue == items.count {
                head = "\(items.count) \(noun(items.count)) overdue, nothing else due \(phrase(ask.when))"
            } else if overdue > 0 {
                head += ", \(overdue) of them overdue"
            }
        }
        var answer = head + ":\n" + shown.enumerated().map { line($0.offset + 1, $0.element, when: ask.when) }.joined(separator: "\n")
        if items.count > shown.count { answer += "\n\u{2026}and \(items.count - shown.count) more." }
        if let problem, ask.source == .both { answer += "\n\n" + problem }
        answer += hint()
        return answer
    }

    /// A short hint under the first few answers, so the next words are easy to find.
    private static func hint() -> String {
        let shown = UserDefaults.standard.integer(forKey: hintsKey)
        guard shown < 3 else { return "" }
        UserDefaults.standard.set(shown + 1, forKey: hintsKey)
        let move = ChatCopyMove.isOn ? " To change its day, say \u{201C}move number 1 to tomorrow\u{201D}." : ""
        return "\n\nWhen one's done, say \u{201C}tick off number 1\u{201D} or \u{201C}done with the first one\u{201D}." + move
    }

    // MARK: Ticking off from the list

    /// True when the entry is still open in Tasks or Reminders.
    private static func isOpen(_ entry: Entry) -> Bool {
        switch entry.origin {
        case .task(let id): return AppStore.shared.data.tasks.contains { $0.id == id && !$0.isDone }
        case .reminder(let id): return RemindersStore.shared.pending.contains { $0.id == id }
        }
    }

    private static func followUp(_ text: String) async -> String? {
        if undoPhrases.contains(text) {
            guard !lastTicked.isEmpty, Date().timeIntervalSince(tickedAt) < undoLife,
                  tickedAt > ChatCopyTick.lastTickAt else { return nil }
            return putBack()
        }
        guard listIsFresh, let names = tickNames(text) else { return nil }
        if lastEntries.contains(where: { if case .reminder = $0.origin { return true } else { return false } }),
           RemindersStore.shared.access == .granted {
            await RemindersStore.shared.load()
        }
        let open = lastEntries.filter(isOpen)

        // "Tick it off": fine when just one is left.
        if names.isEmpty {
            guard open.count == 1 else {
                return open.isEmpty ? "Everything I read out is done already."
                    : "Which one? Say its number, from 1 to \(lastEntries.count)."
            }
            return finish(tick([open[0]]), missing: [])
        }

        var picked: [Entry] = []
        var missing: [String] = []
        var already: [String] = []
        for name in names {
            if let spot = ChatCopyTick.place(name) {
                let index = spot < 0 ? lastEntries.count - 1 : spot
                guard lastEntries.indices.contains(index) else {
                    return "I read out \(lastEntries.count). Say a number from 1 to \(lastEntries.count)."
                }
                let entry = lastEntries[index]
                if !isOpen(entry) { already.append(entry.title) }
                else if !picked.contains(entry) { picked.append(entry) }
                continue
            }
            let ranked = open
                .map { (entry: $0, score: ChatCopyTick.score($0.title, name)) }
                .filter { $0.score >= 1 }
            guard let best = ranked.map({ $0.score }).max() else { missing.append(name); continue }
            let top = ranked.filter { $0.score == best }.map { $0.entry }
            if Set(top.map { ChatCopyTick.clean($0.title) }).count > 1 {
                let titles = top.prefix(3).map(\.title)
                return "Which one did you mean: \(spoken(titles, joiner: "or"))? I haven't ticked anything yet."
            }
            if !picked.contains(top[0]) { picked.append(top[0]) }
        }
        // A name that isn't on this list ("tick off milk" for Groceries) goes on to the other list commands.
        guard !picked.isEmpty else {
            if !already.isEmpty { return "\(spoken(already, joiner: "and")) is done already." }
            return nil
        }
        return finish(tick(picked), missing: missing)
    }

    /// Ticks the entries off in Tasks or Reminders; returns the ones that were.
    private static func tick(_ entries: [Entry]) -> [Entry] {
        let store = RemindersStore.shared
        var ticked: [Entry] = []
        for entry in entries {
            switch entry.origin {
            case .task(let id):
                guard AppStore.shared.data.tasks.contains(where: { $0.id == id && !$0.isDone }) else { continue }
                AppStore.shared.toggleTask(id)
                ticked.append(entry)
            case .reminder(let id):
                guard let item = store.pending.first(where: { $0.id == id }) else { continue }
                store.setDone(item, true)
                if !store.pending.contains(where: { $0.id == id }) { ticked.append(entry) }
            }
        }
        return ticked
    }

    private static func finish(_ ticked: [Entry], missing: [String]) -> String {
        guard !ticked.isEmpty else { return "I couldn't tick that off just now. Try again on the Tasks or Reminders screen." }
        lastTicked = ticked
        tickedAt = Date()
        lastAt = Date()
        var answer = "Ticked off \(spoken(ticked.map(\.title), joiner: "and"))."
        let left = lastEntries.filter(isOpen)
        switch left.count {
        case 0: answer += lastWhen == .overdue ? " Nothing overdue now." : " That's everything due \(phrase(lastWhen)) done."
        case 1: answer += " Just \(left[0].title) left."
        default: answer += " \(left.count) left \(lastWhen == .overdue ? "overdue" : "due \(phrase(lastWhen))")."
        }
        if !missing.isEmpty {
            answer += " I couldn't find \(spoken(missing.map { "\u{201C}\($0)\u{201D}" }, joiner: "or")) in what I read out."
        }
        return answer
    }

    /// "Put it back": takes back the last tick made from this list.
    private static func putBack() -> String {
        let store = RemindersStore.shared
        var back: [Entry] = []
        for entry in lastTicked {
            switch entry.origin {
            case .task(let id):
                guard AppStore.shared.data.tasks.contains(where: { $0.id == id && $0.isDone }) else { continue }
                AppStore.shared.toggleTask(id)
                back.append(entry)
            case .reminder(let id):
                guard let item = store.done.first(where: { $0.id == id }) else { continue }
                store.setDone(item, false)
                back.append(entry)
            }
        }
        lastTicked = []
        tickedAt = .distantPast
        guard !back.isEmpty else { return "I couldn't put that back. It may have changed on the Tasks or Reminders screen." }
        return "Put \(spoken(back.map(\.title), joiner: "and")) back."
    }

    private static func spoken(_ titles: [String], joiner: String) -> String {
        let clean = titles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard clean.count > 1 else { return clean.first ?? "" }
        return clean.dropLast().joined(separator: ", ") + " \(joiner) " + (clean.last ?? "")
    }
}

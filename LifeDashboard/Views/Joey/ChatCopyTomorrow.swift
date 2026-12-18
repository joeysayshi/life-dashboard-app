import Foundation
import EventKit

/// Ask Joey "what's on tomorrow?" (daily feature, 30 Nov, next on the ideas list after "Plan tomorrow
/// from the menu bar panel"): in the evening, Joey answers straight away with tomorrow's first calendar
/// event (and how many more there are), then everything due tomorrow from the Tasks screen and Apple
/// Reminders as one numbered list, the same list "what's due tomorrow?" gives (Views/Joey/ChatCopyDue.swift).
/// Because it's that same list, "tick off number 2" and "move number 2 to today" work straight after
/// (ChatCopyDue and ChatCopyMove). On top of that, for 30 minutes:
/// - "add milk for tomorrow", "put milk on tomorrow's list", "add bread and eggs tomorrow" adds a task
///   due tomorrow on the Tasks screen (and it joins the numbered list, so "number 4" means it)
/// - "add milk" or "add milk too" on its own does the same, while tomorrow's list is the last list Joey read
///   (after "read my Groceries list", plain "add milk" still goes on Groceries, as before)
/// - "take it off" or "scratch that" takes back what was just added (10 minutes)
///
/// Words it understands (with or without "Joey", "please", "can you", "tell me"):
/// "what's on tomorrow?", "what have I got on tomorrow?", "what am I doing tomorrow?",
/// "what does tomorrow look like?", "how's tomorrow looking?", "what's the plan for tomorrow?",
/// "read tomorrow's list", "what's on my list for tomorrow?"
///
/// It's one of Joey's instant commands (JoeyFast, no AI call). Events are only read when Calendar
/// access is already allowed (it never asks); Reminders follow "Let Joey use Reminders" as in
/// ChatCopyDue. Tasks change through AppStore (synced as usual). Nothing new is sent anywhere.
/// Texted requests (TextLink) never come here.
/// Switch in Settings, Joey, "Memory and conversation": "Ask Joey \u{201C}what\u{2019}s on tomorrow?\u{201D}"
/// (UserDefaults joey.chatCopy.tomorrow, on; shown under "Ask Joey “what’s due today?”", which it needs).
@MainActor
enum ChatCopyTomorrow {
    nonisolated static let key = "joey.chatCopy.tomorrow"
    /// How many times the "say add milk for tomorrow" hint has been added (shown the first 3 times).
    nonisolated static let hintsKey = "joey.chatCopy.tomorrow.hints"

    static var isOn: Bool {
        ChatCopyDue.isOn && (UserDefaults.standard.object(forKey: key) as? Bool ?? true)
    }

    /// How long "add milk for tomorrow" still means tomorrow's list.
    static let listLife: TimeInterval = 30 * 60
    /// How long "take it off" can take back the last add.
    static let undoLife: TimeInterval = 10 * 60

    /// When Joey last read out tomorrow.
    private static var askedAt: Date = .distantPast
    /// The tasks the last add made, so "take it off" knows what to take back.
    private static var lastAdded: [UUID] = []
    private static var addedAt: Date = .distantPast

    // MARK: Understanding the request

    /// Plain lowercase words (keeping apostrophes), with friendly words at the start and end taken off.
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
            for tail in [" please", " for me", " thanks", " thank you", " joey", " then"] where text.hasSuffix(tail) {
                text = String(text.dropLast(tail.count)); trimmed = true
            }
        }
        return text.replacingOccurrences(of: "tomorrows", with: "tomorrow's")
    }

    /// "what's on tomorrow", "what have i got on for tomorrow", "what am i doing tomorrow", "what's the plan tomorrow".
    private static let askPattern = #"^(?:what(?:'s|s| is)? on|what have i got(?: on)?|what've i got(?: on)?|whatve i got(?: on)?|what do i have(?: on)?|what have i(?: got)? planned|what am i doing|what(?:'s|s| is) happening|what(?:'s|s| is) my day(?: like)?|what(?:'s|s| is) (?:the|my) plan|what(?:'s|s| is) on my list|what(?:'s|s| is) my list)(?: for)? tomorrow$"#
    private static let askPhrases: Set<String> = [
        "what does tomorrow look like", "what's tomorrow look like", "whats tomorrow look like",
        "what's tomorrow looking like", "whats tomorrow looking like", "how does tomorrow look",
        "how's tomorrow looking", "hows tomorrow looking", "how is tomorrow looking", "how's tomorrow",
        "tomorrow's list", "read tomorrow's list", "what's on tomorrow's list", "whats on tomorrow's list",
        "what is on tomorrow's list", "what's tomorrow", "whats tomorrow", "plan for tomorrow",
        "my plan for tomorrow", "what's the plan for tomorrow", "run me through tomorrow", "go through tomorrow",
    ]

    static func isAsk(_ text: String) -> Bool {
        if askPhrases.contains(text) { return true }
        return text.range(of: askPattern, options: .regularExpression) != nil
    }

    /// "add milk for tomorrow", "put milk on tomorrow's list", "add bread and eggs tomorrow too".
    private static let addTomorrowPattern = #"^(?:add|put|stick|pop|throw|chuck) (.+?)(?: (?:on|to|for|onto|in|into))? (?:tomorrow's list|the list for tomorrow|my list for tomorrow|tomorrow)(?: too| as well| also)?$"#
    /// "add milk", "add milk too", "stick milk on there" (only while tomorrow's list is the last one read).
    private static let addPlainPattern = #"^(?:add|stick|pop|chuck) (.+?)(?: on there| on it| to it| to that| to the list| on the list| on that list| to that list)?(?: too| as well| also)?$"#

    private static let takeBackPhrases: Set<String> = [
        "take it off", "take that off", "take them off", "take it off again", "take that off again",
        "scratch that", "scrap that", "don't add that", "dont add that", "undo that", "undo the add",
        "take it back off", "remove it", "remove that",
    ]

    private static func firstGroup(_ text: String, _ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range]).trimmingCharacters(in: .whitespaces)
    }

    /// The names in "milk, bread and eggs".
    private static func names(_ body: String) -> [String] {
        body.replacingOccurrences(of: ", and ", with: ", ")
            .replacingOccurrences(of: " and ", with: ", ")
            .replacingOccurrences(of: " & ", with: ", ")
            .components(separatedBy: ", ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { $0.hasPrefix("some ") ? String($0.dropFirst(5)) : $0 }
            .filter { !$0.isEmpty }
    }

    // MARK: Answering

    /// Joey's instant answer, or nil when the request isn't one of these (or the switch is off).
    static func instant(_ raw: String) async -> String? {
        guard isOn else { return nil }
        let text = clean(raw)
        guard !text.isEmpty else { return nil }
        if isAsk(text) { return await answer() }
        return followUp(text)
    }

    /// True while tomorrow is still the list Joey read out last (and "number 2" means it).
    private static var listIsFresh: Bool {
        guard Date().timeIntervalSince(askedAt) < listLife, ChatCopyDue.lastSaid == .tomorrow else { return false }
        return true
    }

    /// True when no Reminders list ("read my Groceries list") was read after tomorrow's list.
    private static var newestList: Bool {
        guard listIsFresh else { return false }
        if let read = ChatCopyTick.readListAt, read > askedAt { return false }
        return true
    }

    private static var tomorrow: Date { Day.adding(1, to: Day.start(Date())) }

    /// The Spoken greeting just said what's on tomorrow (TapIn/SpokenTomorrow.swift), after handing the
    /// list to ChatCopyDue.adoptSpokenTomorrow, so "add milk for tomorrow" works for the next 30 minutes.
    static func adoptSpoken() {
        guard isOn else { return }
        askedAt = Date()
        lastAdded = []
    }

    private static func answer() async -> String {
        let day = tomorrow
        var parts: [String] = []
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE d MMMM"
        var head = "Tomorrow, \(formatter.string(from: day))."
        if let calendar = calendarLine(day) { head += " " + calendar }
        parts.append(head)

        let due = await ChatCopyDue.tomorrowAnswer()
        parts.append(due.text)
        askedAt = Date()
        lastAdded = []

        var answer = parts.joined(separator: "\n\n")
        let shown = UserDefaults.standard.integer(forKey: hintsKey)
        if shown < 3 {
            UserDefaults.standard.set(shown + 1, forKey: hintsKey)
            let move = due.count > 0 && ChatCopyMove.isOn ? "\u{201C}move number 1 to today\u{201D} or " : ""
            answer += "\n\nSay \(move)\u{201C}add milk for tomorrow\u{201D} to change it."
        }
        return answer
    }

    /// "First up: Dentist at 9:00 am, then 2 more (the last at 4:30 pm). All day: Mum's birthday."
    private static func calendarLine(_ day: Date) -> String? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let next = Day.adding(1, to: day)
        let events = CalendarService.shared.upcoming(days: 2).filter { event in
            event.isAllDay ? (event.start < next && event.end > day) : (event.start >= day && event.start < next)
        }
        let timed = events.filter { !$0.isAllDay }.sorted { $0.start < $1.start }
        let allDay = events.filter(\.isAllDay).map(\.title)
        guard !events.isEmpty else { return "Nothing on the calendar." }
        var line = ""
        if let first = timed.first {
            let time = first.start.formatted(date: .omitted, time: .shortened)
            line = "First on the calendar: \(first.title) at \(time)"
            if !first.location.isEmpty { line += " (\(first.location.components(separatedBy: "\n").first ?? first.location))" }
            if timed.count > 1, let last = timed.last {
                let more = timed.count - 1
                line += ", then \(more) more \(more == 1 ? "event" : "events")"
                if more > 1 { line += ", the last at \(last.start.formatted(date: .omitted, time: .shortened))" }
                else { line += " at \(last.start.formatted(date: .omitted, time: .shortened))" }
            }
            line += "."
        }
        if !allDay.isEmpty {
            line += (line.isEmpty ? "" : " ") + "All day: \(spoken(allDay))."
        }
        return line
    }

    // MARK: After the answer

    private static func followUp(_ text: String) -> String? {
        if takeBackPhrases.contains(text) {
            guard !lastAdded.isEmpty, Date().timeIntervalSince(addedAt) < undoLife, newestList else { return nil }
            return takeBack()
        }
        guard listIsFresh else { return nil }
        if let body = firstGroup(text, addTomorrowPattern) { return add(names(body)) }
        if newestList, let body = firstGroup(text, addPlainPattern) {
            // "add a timer", "add that to my calendar" and the like aren't for tomorrow's list.
            if ["calendar", "timer", "alarm", "playlist", "queue", "note"].contains(where: { body.contains($0) }) { return nil }
            return add(names(body))
        }
        return nil
    }

    private static func add(_ names: [String]) -> String? {
        guard !names.isEmpty, names.count <= 8 else { return nil }
        let day = tomorrow
        let store = AppStore.shared
        var added: [String] = []
        var already: [String] = []
        var ids: [UUID] = []
        for name in names {
            let title = name.prefix(1).uppercased() + name.dropFirst()
            let exists = store.data.tasks.contains { task in
                !task.isDone && task.title.caseInsensitiveCompare(title) == .orderedSame
                    && (task.due.map { Day.isSameDay($0, day) } ?? false)
            }
            if exists { already.append(title); continue }
            guard let task = store.addTask(title, due: day) else { continue }
            ids.append(task.id)
            added.append(task.title)
            ChatCopyDue.noteAdded(ChatCopyDue.Entry(origin: .task(task.id), title: task.title, due: day,
                                                    hasTime: false, place: "Tasks", overdue: false))
        }
        askedAt = Date()
        guard !added.isEmpty else {
            return already.isEmpty ? nil : "\(spoken(already)) \(already.count == 1 ? "is" : "are") already on tomorrow's list."
        }
        lastAdded = ids
        addedAt = Date()
        var answer = "Added \(spoken(added)) for tomorrow."
        let count = store.data.tasks.filter { !$0.isDone && ($0.due.map { Day.isSameDay($0, day) } ?? false) }.count
            + RemindersStore.shared.pending.filter { $0.due.map { Day.isSameDay($0, day) } ?? false }.count
        answer += " That makes \(count) for tomorrow."
        if !already.isEmpty { answer += " \(spoken(already)) \(already.count == 1 ? "was" : "were") on it already." }
        return answer
    }

    private static func takeBack() -> String {
        let store = AppStore.shared
        var gone: [String] = []
        for id in lastAdded {
            guard let task = store.data.tasks.first(where: { $0.id == id }) else { continue }
            gone.append(task.title)
            store.deleteTask(id)
            ChatCopyDue.noteRemoved(.task(id))
        }
        lastAdded = []
        addedAt = .distantPast
        guard !gone.isEmpty else { return "I couldn't take that off. It may have changed on the Tasks screen." }
        return "Took \(spoken(gone)) off tomorrow's list."
    }

    private static func spoken(_ titles: [String]) -> String {
        guard titles.count > 1 else { return titles.first ?? "" }
        return titles.dropLast().joined(separator: ", ") + " and " + (titles.last ?? "")
    }
}

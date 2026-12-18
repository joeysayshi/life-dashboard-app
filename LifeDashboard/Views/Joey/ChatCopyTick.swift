import Foundation

/// Tick off from Joey's list (daily feature, 29 Nov, top of Joey's ideas list): after Joey reads one of
/// your Reminders lists ("read my Groceries list", Views/Joey/ChatCopyRead.swift), say or type
/// "tick off milk" or "I got the eggs" and it's ticked off in Reminders straight away (one of Joey's
/// instant commands in JoeyFast, no AI call). It syncs to the iPhone the way Reminders always does.
///
/// Words it understands (with or without "Joey", "please", "can you"):
/// - "tick off milk", "tick milk off", "check off the eggs", "cross off bread", "mark milk as done"
/// - "I got the eggs", "got milk", "I've got the bread", "I bought milk", "picked up the eggs", "grabbed the bread"
/// - several at once: "tick off milk and eggs", "I got the eggs, bread and milk"
/// - by number from the list Joey just read: "tick off number 2", "tick off the second one", "the last one"
/// - "put it back", "untick that", "untick milk", "put the milk back": takes back what was just ticked
///
/// "Tick off …" looks at the list Joey read last, then (when the name is an exact match) any open
/// reminder. "I got …" and numbers only work for 30 minutes after Joey reads a list, and only on that
/// list, so ordinary chat like "I got the job" still goes to Joey's AI. When two reminders fit equally
/// well ("milk": Oat milk, Almond milk) nothing is ticked and Joey asks which one.
/// Needs "Let Joey use Reminders" on the Reminders screen. Texted requests (TextLink) never come here.
/// Switch in Settings, Joey, "Memory and conversation", under "Ask Joey to read a Reminders list or note":
/// "Tick things off after Joey reads a list" (UserDefaults joey.chatCopy.tick, on).
@MainActor
enum ChatCopyTick {
    nonisolated static let key = "joey.chatCopy.tick"
    /// How many times the "say tick off" hint has been added under a read list (shown the first 3 times).
    nonisolated static let hintsKey = "joey.chatCopy.tick.hints"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// How long after reading a list "I got …" and numbers still mean that list.
    static let listLife: TimeInterval = 30 * 60
    /// How long "put it back" can take back the last tick.
    static let undoLife: TimeInterval = 10 * 60

    /// The Reminders list Joey read last, with its reminders in the order he read them.
    private struct ReadList {
        var id: String
        var title: String
        var order: [String]
        var at: Date
    }

    private static var lastList: ReadList?
    private static var lastTicked: [ReminderItem] = []
    private static var tickedAt: Date = .distantPast

    /// Called by ChatCopyRead when it reads a Reminders list out.
    static func remember(listID: String, title: String, order: [String]) {
        lastList = ReadList(id: listID, title: title, order: order, at: Date())
    }

    /// A short hint added under the first few lists Joey reads, so the words are easy to find.
    static func hint() -> String {
        guard isOn, RemindersStore.shared.joeyMayUse else { return "" }
        let shown = UserDefaults.standard.integer(forKey: hintsKey)
        guard shown < 3 else { return "" }
        UserDefaults.standard.set(shown + 1, forKey: hintsKey)
        let add = ChatCopyAdd.isOn ? " To put something on it, say \u{201C}add\u{201D} and its name." : ""
        return "\n\nWhen you get one, say \u{201C}tick off\u{201D} and its name, or \u{201C}I got the \u{2026}\u{201D}." + add
    }

    private static var recentList: ReadList? {
        guard let list = lastList, Date().timeIntervalSince(list.at) < listLife else { return nil }
        return list
    }

    /// The list Joey read last, while "I got …" still means it. "Add bread" puts things on this one
    /// (Views/Joey/ChatCopyAdd.swift).
    static var readListForAdding: (id: String, title: String)? {
        recentList.map { (id: $0.id, title: $0.title) }
    }

    /// When Joey last read a list out (nil once "I got …" no longer means it). "What's due today?"
    /// (Views/Joey/ChatCopyDue.swift) uses it to tell which list "tick off number 2" means.
    static var readListAt: Date? { recentList?.at }
    /// When something was last ticked off here, so "put it back" undoes whichever tick came last.
    static var lastTickAt: Date { tickedAt }

    /// Keeps the list Joey read fresh after something was added to it, so the next "add …" or "I got …" still works.
    static func touchReadList() {
        if var list = lastList { list.at = Date(); lastList = list }
    }

    // MARK: Understanding the request

    enum Verb: Equatable {
        case tick   // "tick off", "check off", "cross off", "mark … as done"
        case got    // "I got", "bought", "picked up"
        case undo   // "put it back", "untick"
    }

    struct Ask: Equatable {
        var verb: Verb
        /// What was named, or empty for "it" / "that" / "them".
        var names: [String]
    }

    private static let tickStarts = ["tick off ", "check off ", "cross off ", "strike off ", "mark off ", "tick "]
    /// Verbs that need " off" (or "as done") after the name: "cross milk off", "mark milk as done".
    private static let tickWraps = ["cross ", "check ", "mark ", "strike "]
    private static let tickEnds = [" off", " as done", " as bought", " done", " as got", " as complete"]
    private static let gotStarts = [
        "i've got ", "i have got ", "ive got ", "i got ", "got ", "i've bought ", "i have bought ", "ive bought ",
        "i bought ", "bought ", "i've picked up ", "ive picked up ", "i picked up ", "picked up ",
        "i've grabbed ", "ive grabbed ", "i grabbed ", "grabbed ",
    ].sorted { $0.count > $1.count }
    private static let undoPhrases: Set<String> = [
        "put it back", "put that back", "put them back", "put it back on", "put that back on", "put them back on",
        "untick that", "untick it", "untick them", "uncheck that", "uncheck it", "uncheck them",
        "undo that tick", "undo the tick", "undo ticking that", "undo ticking it",
    ]
    /// Words that stand for whatever was just mentioned.
    private static let pronouns: Set<String> = ["it", "that", "them", "those", "this", "these", "that one", "this one"]

    /// Works out whether the request ticks something off (or puts it back); nil for anything else.
    static func ask(in raw: String) -> Ask? {
        var text = raw.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: #"[^a-z0-9'&\-, ]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s*,\s*"#, with: ", ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        // Friendly words at the start and end don't change what's asked.
        var trimmed = true
        while trimmed {
            trimmed = false
            for lead in ["hey joey ", "joey ", "hey jarvis ", "jarvis ", "please ", "can you ", "could you ",
                         "would you ", "will you ", "ok ", "okay ", "just ", "now ", "yep ", "yeah ", "and ",
                         "also ", "right ", "so "] where text.hasPrefix(lead) {
                text = String(text.dropFirst(lead.count)); trimmed = true
            }
            for tail in [" please", " for me", " thanks", " thank you", " joey", " now", " too", " already",
                         " as well", " in reminders", " off the list", " off my list", " from the list",
                         " from my list", " on the list", " on my list", " off it", " from it"] where text.hasSuffix(tail) {
                text = String(text.dropLast(tail.count)); trimmed = true
            }
            text = text.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        }
        guard !text.isEmpty else { return nil }

        // Putting something back.
        if undoPhrases.contains(text) { return Ask(verb: .undo, names: []) }
        for start in ["untick ", "uncheck ", "untick off "] where text.hasPrefix(start) {
            return Ask(verb: .undo, names: names(String(text.dropFirst(start.count))))
        }
        if text.hasPrefix("put "), text.hasSuffix(" back") {
            let name = String(text.dropFirst("put ".count).dropLast(" back".count))
            return Ask(verb: .undo, names: names(name))
        }

        // Ticking off.
        for start in tickStarts where text.hasPrefix(start) {
            var rest = String(text.dropFirst(start.count))
            for end in tickEnds where rest.hasSuffix(end) { rest = String(rest.dropLast(end.count)); break }
            let found = names(rest)
            return found.isEmpty && !pronouns.contains(rest) ? nil : Ask(verb: .tick, names: found)
        }
        for start in tickWraps where text.hasPrefix(start) {
            let rest = String(text.dropFirst(start.count))
            guard let end = tickEnds.first(where: { rest.hasSuffix($0) }) else { continue }
            let name = String(rest.dropLast(end.count))
            let found = names(name)
            return found.isEmpty && !pronouns.contains(name) ? nil : Ask(verb: .tick, names: found)
        }
        for start in gotStarts where text.hasPrefix(start) {
            let rest = String(text.dropFirst(start.count))
            let found = names(rest)
            return found.isEmpty ? nil : Ask(verb: .got, names: found)
        }
        return nil
    }

    /// Splits "milk, eggs and bread" into its names. The whole phrase is kept first, so a reminder
    /// called "Salt and pepper" still matches as one.
    private static func names(_ phrase: String) -> [String] {
        let whole = clean(phrase)
        guard !whole.isEmpty, !pronouns.contains(whole) else { return [] }
        let parts = whole
            .replacingOccurrences(of: ", and ", with: ", ")
            .replacingOccurrences(of: " and ", with: ", ")
            .replacingOccurrences(of: " & ", with: ", ")
            .components(separatedBy: ", ")
            .map(clean)
            .filter { !$0.isEmpty }
        guard parts.count <= 8, parts.allSatisfy({ $0.split(separator: " ").count <= 6 }) else { return [] }
        return parts.count > 1 ? [whole] + parts : parts
    }

    /// Lower case, no punctuation, and no "the", "some", "a" or "my" in front.
    static func clean(_ text: String) -> String {
        var t = text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[^a-z0-9'& ]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        var trimmed = true
        while trimmed {
            trimmed = false
            for lead in ["the ", "some ", "a ", "an ", "my ", "our ", "those ", "that ", "these ", "this "] where t.hasPrefix(lead) {
                t = String(t.dropFirst(lead.count)); trimmed = true
            }
        }
        return t
    }

    /// How close a reminder's title is to the name said: 3 exact, 2 the same give or take a plural,
    /// 1 every word said is in the title (or the other way round), 0 not at all.
    static func score(_ title: String, _ name: String) -> Int {
        let t = clean(title)
        guard !t.isEmpty, !name.isEmpty else { return 0 }
        if t == name { return 3 }
        for end in ["s", "es"] where t + end == name || name + end == t { return 2 }
        if t.hasSuffix("ies"), String(t.dropLast(3)) + "y" == name { return 2 }
        if name.hasSuffix("ies"), String(name.dropLast(3)) + "y" == t { return 2 }
        let titleWords = Set(t.split(separator: " ").map { singular(String($0)) })
        let nameWords = Set(name.split(separator: " ").map { singular(String($0)) })
        if name.count >= 3, nameWords.isSubset(of: titleWords) { return 1 }
        if t.count >= 3, titleWords.isSubset(of: nameWords) { return 1 }
        return 0
    }

    private static func singular(_ word: String) -> String {
        if word.hasSuffix("ies"), word.count > 4 { return String(word.dropLast(3)) + "y" }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), word.count > 3 { return String(word.dropLast()) }
        return word
    }

    /// "number 2", "2", "the second one", "the last one": a place in the list Joey read (0 = first, -1 = last).
    static func place(_ name: String) -> Int? {
        var t = name
        for lead in ["number ", "no ", "item ", "the "] where t.hasPrefix(lead) { t = String(t.dropFirst(lead.count)) }
        for tail in [" one", " thing", " item"] where t.hasSuffix(tail) { t = String(t.dropLast(tail.count)) }
        if let n = Int(t.replacingOccurrences(of: #"(st|nd|rd|th)$"#, with: "", options: .regularExpression)), n >= 1, n <= 99 {
            return n - 1
        }
        let words = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]
        if let n = words.firstIndex(of: t) { return n }
        if t == "last" { return -1 }
        return nil
    }

    // MARK: Answering

    /// Joey's instant answer, or nil when the request isn't one of these (or the switch is off).
    static func instant(_ raw: String) async -> String? {
        guard isOn, let ask = ask(in: raw) else { return nil }
        let store = RemindersStore.shared
        guard store.joeyMayUse, store.access == .granted else { return nil }
        // "I got …" only means a list Joey just read.
        let list = recentList
        if ask.verb == .got, list == nil { return nil }
        if ask.verb == .undo { return putBack(ask) }
        await store.load()

        // "Tick that off": fine when the list Joey read has just one thing left.
        if ask.names.isEmpty {
            guard let list else { return nil }
            let open = store.items(in: .list(list.id))
            guard open.count == 1 else {
                return open.isEmpty ? "\(list.title) is all done already."
                    : "Which one? Say its name, or a number from \(list.title)."
            }
            return tick([open[0]], missing: [], listTitle: list.title, listID: list.id)
        }

        // Try the whole phrase first ("salt and pepper"), then each part.
        var names = ask.names
        if names.count > 1, let whole = names.first {
            names = wholeFits(whole, in: list, verb: ask.verb) ? [whole] : Array(names.dropFirst())
        }

        var picked: [ReminderItem] = []
        var missing: [String] = []
        for name in names {
            switch match(name, in: list, verb: ask.verb) {
            case .found(let item)?:
                if !picked.contains(where: { $0.id == item.id }) { picked.append(item) }
            case .unsure(let options)?:
                let titles = options.prefix(3).map(\.title)
                return "Which one did you mean: \(spoken(titles, joiner: "or"))? I haven't ticked anything yet."
            case nil:
                missing.append(name)
            }
        }
        // Nothing fitted: "I got the job", or "tick off meditation" for a habit, goes on to Joey's AI as before.
        guard !picked.isEmpty else { return nil }
        let sameList = picked.allSatisfy { $0.listID == picked[0].listID }
        let listID = sameList ? picked[0].listID : nil
        let listTitle = listID.flatMap { store.list($0)?.title } ?? picked[0].listName
        return tick(picked, missing: missing, listTitle: sameList ? listTitle : nil, listID: listID)
    }

    /// True when a whole phrase like "salt and pepper" is itself the name of one open reminder.
    private static func wholeFits(_ whole: String, in list: ReadList?, verb: Verb) -> Bool {
        let store = RemindersStore.shared
        var pool: [ReminderItem] = []
        if let list { pool += store.items(in: .list(list.id)) }
        if verb == .tick || list == nil { pool += store.pending }
        return pool.contains { score($0.title, whole) >= 2 }
    }

    private enum Match {
        case found(ReminderItem)
        case unsure([ReminderItem])
    }

    /// The open reminder a name (or a number) points at.
    private static func match(_ name: String, in list: ReadList?, verb: Verb) -> Match? {
        let store = RemindersStore.shared
        if let list, let spot = place(name) {
            let open = Set(store.items(in: .list(list.id)).map(\.id))
            let ids = list.order
            guard !ids.isEmpty else { return nil }
            let index = spot < 0 ? ids.count - 1 : spot
            guard index < ids.count, open.contains(ids[index]),
                  let item = store.pending.first(where: { $0.id == ids[index] }) else { return nil }
            return .found(item)
        }
        // The list Joey read first; after that, only a clear "tick off" looks at every list, and only for a close match.
        var pools: [(items: [ReminderItem], needed: Int)] = []
        if let list { pools.append((store.items(in: .list(list.id)), 1)) }
        if verb == .tick { pools.append((store.pending, 2)) }
        for pool in pools {
            let ranked = pool.items
                .map { (item: $0, score: score($0.title, name)) }
                .filter { $0.score >= pool.needed }
            guard let best = ranked.map({ $0.score }).max() else { continue }
            let top = ranked.filter { $0.score == best }.map { $0.item }
            let titles = Set(top.map { clean($0.title) })
            // Two reminders with the very same name: the first one is fine.
            if titles.count == 1 { return .found(top[0]) }
            return .unsure(top)
        }
        return nil
    }

    /// Ticks the reminders off and says how many are left.
    private static func tick(_ items: [ReminderItem], missing: [String], listTitle: String?, listID: String?) -> String {
        let store = RemindersStore.shared
        var ticked: [ReminderItem] = []
        for item in items {
            store.setDone(item, true)
            if !store.pending.contains(where: { $0.id == item.id }) { ticked.append(item) }
        }
        guard !ticked.isEmpty else {
            return "I couldn't tick that off. Reminders didn't let me change \(listTitle ?? "that list")."
        }
        lastTicked = ticked
        tickedAt = Date()
        if var list = lastList, list.id == listID { list.at = Date(); lastList = list }

        var answer = "Ticked off \(spoken(ticked.map(\.title), joiner: "and"))."
        if let listID, let listTitle {
            let left = store.items(in: .list(listID))
            switch left.count {
            case 0: answer += " That's everything on \(listTitle) done."
            case 1: answer += " Just \(left[0].title) left on \(listTitle)."
            default: answer += " \(left.count) left on \(listTitle)."
            }
        }
        if !missing.isEmpty { answer += " I couldn't find \(quoted(missing)) on it." }
        return answer
    }

    /// "Put it back" / "untick milk": takes back the last tick (or the named one from it).
    private static func putBack(_ ask: Ask) -> String? {
        let store = RemindersStore.shared
        let recent = Date().timeIntervalSince(tickedAt) < undoLife ? lastTicked : []
        var items = recent
        if !ask.names.isEmpty {
            // A named one: from the last tick, or anything ticked off in Reminders lately.
            let pool = recent + store.done.filter { item in !recent.contains(where: { $0.id == item.id }) }
            let names = ask.names.count > 1 ? Array(ask.names.dropFirst()) : ask.names
            items = names.compactMap { name in
                pool.map { (item: $0, score: score($0.title, name)) }
                    .filter { $0.score >= 2 }
                    .max { $0.score < $1.score }?.item
            }
            guard !items.isEmpty else { return nil }
        }
        guard !items.isEmpty else { return nil }
        for item in items { store.setDone(item, false) }
        lastTicked.removeAll { item in items.contains(where: { $0.id == item.id }) }
        let where_ = items[0].listName.isEmpty ? "" : " on \(items[0].listName)"
        return "Put \(spoken(items.map(\.title), joiner: "and")) back\(where_)."
    }

    // MARK: Words

    private static func spoken(_ titles: [String], joiner: String) -> String {
        let clean = titles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard clean.count > 1 else { return clean.first ?? "" }
        return clean.dropLast().joined(separator: ", ") + " \(joiner) " + (clean.last ?? "")
    }

    private static func quoted(_ names: [String]) -> String {
        spoken(names.map { "\u{201C}\($0)\u{201D}" }, joiner: "or")
    }
}

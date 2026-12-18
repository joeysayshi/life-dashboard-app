import Foundation

/// Add to Joey's list (daily feature, 29 Nov, Joey's own request in the ideas list): after Joey reads
/// one of your Reminders lists ("read my Groceries list", Views/Joey/ChatCopyRead.swift), say or type
/// "add bread" or "put cheese on it too" and it goes on that same list straight away (one of Joey's
/// instant commands in JoeyFast, no AI call). It syncs to the iPhone the way Reminders always does.
///
/// Words it understands (with or without "Joey", "please", "can you", "too", "as well"):
/// - "add bread", "add bread to it", "add bread to the list", "add bread to Groceries"
/// - "put cheese on it", "put cheese on the list too", "stick milk on there", "pop eggs on it"
/// - several at once: "add bread, cheese and milk" ("salt and pepper" stays one when a reminder has that name)
/// - "take it off", "scratch that", "don't add that": takes back what was just added (10 minutes)
///
/// It only listens for 30 minutes after Joey reads a list (the same time as "I got …" in
/// ChatCopyTick), and only adds to that list. Anything that sounds like something else goes on to
/// Joey's AI as before: "add 15 minutes" (the focus timer), "add a reminder to call Mum tomorrow",
/// "add bread to Packing" when Groceries was read, "put Spotify on the left".
/// Something already on the list isn't added twice ("Bread's already on Groceries."), and something
/// ticked off there is put back instead of made again. "Take it off" ticks the new reminder off
/// rather than deleting it, so nothing is ever lost (it's in Completed in Reminders).
/// Needs "Let Joey use Reminders" on the Reminders screen. Texted requests (TextLink) never come here.
/// Switch in Settings, Joey, "Memory and conversation", under "Tick things off after Joey reads a list":
/// "Add things after Joey reads a list" (UserDefaults joey.chatCopy.add, on).
@MainActor
enum ChatCopyAdd {
    nonisolated static let key = "joey.chatCopy.add"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// How long "take it off" can take back the last add.
    static let takeBackLife: TimeInterval = 10 * 60

    /// The reminders the last add made (or put back), so "take it off" knows what to take back.
    private static var lastAdded: [String] = []
    private static var lastListTitle = ""
    private static var addedAt: Date = .distantPast

    // MARK: Understanding the request

    struct Ask: Equatable {
        /// What to put on the list, as said. Empty for "take it off".
        var names: [String]
        var takeBack: Bool
    }

    /// Verbs that add with or without "to it": "add bread".
    private static let addStarts = ["add ", "write down ", "note down ", "jot down "]
    /// Verbs that only add with "on it" / "on the list" after the name: "put cheese on it".
    private static let putStarts = ["put ", "stick ", "pop ", "throw ", "chuck ", "whack "]
    private static let takeBackPhrases: Set<String> = [
        "take it off", "take that off", "take them off", "take it off again", "take that off again",
        "take them off again", "take it off the list", "take that off the list", "take them off the list",
        "scratch that", "don't add that", "dont add that", "don't add it", "dont add it",
        "remove it", "remove that", "remove them", "never mind that", "nevermind that",
    ]
    private static let pronouns: Set<String> = ["it", "that", "them", "those", "this", "these", "that one", "this one"]
    /// Words that mean the request is about something other than a shopping-style list item.
    private static let otherWords: Set<String> = [
        "reminder", "reminders", "event", "events", "calendar", "minute", "minutes", "min", "mins", "hour", "hours",
        "second", "seconds", "song", "songs", "playlist", "queue", "alarm", "timer", "note", "notes", "tab", "tabs",
        "dock", "favourite", "favourites", "favorite", "favorites", "tomorrow", "tonight", "today", "focus",
        "block", "habit", "habits", "task", "tasks", "contact", "widget",
    ]
    /// Friendly words at the end that don't change what's asked.
    private static let fillerTails = [
        " please", " for me", " thanks", " thank you", " joey", " now", " too", " as well", " also",
        " in reminders", " again",
    ]

    /// Lower case with only letters, numbers and a little punctuation, and friendly words at the start taken off.
    private static func normal(_ raw: String) -> String {
        var text = raw.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: #"[^a-z0-9'&\-+, ]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s*,\s*"#, with: ", ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        var trimmed = true
        while trimmed {
            trimmed = false
            for lead in ["hey joey ", "joey ", "hey jarvis ", "jarvis ", "please ", "can you ", "could you ",
                         "would you ", "will you ", "ok ", "okay ", "just ", "now ", "yep ", "yeah ", "and ",
                         "also ", "right ", "so ", "oh ", "and also "] where text.hasPrefix(lead) {
                text = String(text.dropFirst(lead.count)); trimmed = true
            }
            for tail in fillerTails where text.hasSuffix(tail) {
                text = String(text.dropLast(tail.count)); trimmed = true
            }
            text = text.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        }
        return text
    }

    /// The endings that point at the list Joey just read: "to it", "on the list", "to Groceries".
    private static func listTails(for title: String) -> [String] {
        var tails = [
            " to it", " to that", " to there", " to the list", " to that list", " to this list", " to my list",
            " to the same list", " on it", " on there", " on that", " on the list", " on that list",
            " on this list", " on my list", " onto it", " onto the list", " in it", " in there",
        ]
        let name = ChatCopyTick.clean(title)
        if !name.isEmpty {
            for prep in ["to", "on", "onto"] {
                for det in ["", "the ", "my "] {
                    tails.append(" \(prep) \(det)\(name) list")
                    tails.append(" \(prep) \(det)\(name)")
                }
            }
        }
        return tails.sorted { $0.count > $1.count }
    }

    /// Works out whether the request adds to the list Joey read (or takes the last add back); nil for anything else.
    static func ask(in raw: String, listTitle: String) -> Ask? {
        let text = normal(raw)
        guard !text.isEmpty else { return nil }
        if takeBackPhrases.contains(text) { return Ask(names: [], takeBack: true) }

        var rest: String?
        var needsTail = false
        for start in addStarts where text.hasPrefix(start) { rest = String(text.dropFirst(start.count)); break }
        if rest == nil {
            for start in putStarts where text.hasPrefix(start) {
                rest = String(text.dropFirst(start.count)); needsTail = true; break
            }
        }
        guard var phrase = rest else { return nil }

        // "… on it too please": friendly words and the list ending, in any order.
        var sawTail = false
        let tails = listTails(for: listTitle)
        var trimmed = true
        while trimmed {
            trimmed = false
            for tail in fillerTails where phrase.hasSuffix(tail) {
                phrase = String(phrase.dropLast(tail.count)); trimmed = true
            }
            if !sawTail, let tail = tails.first(where: { phrase.hasSuffix($0) }) {
                phrase = String(phrase.dropLast(tail.count)); trimmed = true; sawTail = true
            }
            phrase = phrase.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        }
        if needsTail, !sawTail { return nil }

        let whole = ChatCopyTick.clean(phrase)
        guard !whole.isEmpty, !pronouns.contains(whole) else { return nil }
        // "add bread to Packing", "add 15 minutes", "add a reminder to …": not for this list.
        let words = whole.split(separator: " ").map(String.init)
        if words.contains(where: { otherWords.contains($0) }) { return nil }
        if [" to ", " into ", " onto ", " in my ", " on my ", " on the "].contains(where: { " \(whole) ".contains($0) }) { return nil }
        if whole.range(of: #"^\+?\d+\s*(m|h|s|hr|hrs)?$"#, options: .regularExpression) != nil { return nil }

        let parts = whole
            .replacingOccurrences(of: ", and ", with: ", ")
            .replacingOccurrences(of: " and ", with: ", ")
            .replacingOccurrences(of: " & ", with: ", ")
            .components(separatedBy: ", ")
            .map(ChatCopyTick.clean)
            .filter { !$0.isEmpty && !pronouns.contains($0) }
        guard !parts.isEmpty, parts.count <= 12, parts.allSatisfy({ $0.split(separator: " ").count <= 6 }) else { return nil }
        return Ask(names: parts.count > 1 ? [whole] + parts : parts, takeBack: false)
    }

    // MARK: Answering

    /// Joey's instant answer, or nil when the request isn't one of these (or the switch is off).
    static func instant(_ raw: String) async -> String? {
        guard isOn else { return nil }
        let store = RemindersStore.shared
        guard store.joeyMayUse, store.access == .granted else { return nil }

        let read = ChatCopyTick.readListForAdding
        guard let asked = ask(in: raw, listTitle: read?.title ?? lastListTitle) else { return nil }
        // "Take it off" works for a little while after an add, even once the list has gone quiet.
        if asked.takeBack { return takeBack() }
        guard let list = read else { return nil }

        await store.load()
        guard let info = store.list(list.id) else {
            return "I can't find \(list.title) in Reminders any more. It may have been deleted on another device."
        }
        guard info.canEdit else { return "Reminders doesn't let me change \(list.title), so I couldn't add to it." }

        let open = store.items(in: .list(list.id))
        let finished = store.doneItems(inList: list.id)

        // "Salt and pepper" stays one thing when a reminder already has that name.
        var names = asked.names
        if names.count > 1, let whole = names.first {
            let known = (open + finished).contains { ChatCopyTick.score($0.title, whole) >= 2 }
            names = known ? [whole] : Array(names.dropFirst())
        }

        var added: [String] = []
        var putBack: [ReminderItem] = []
        var already: [String] = []
        var failed: [String] = []
        var seen = Set<String>()
        for name in names where seen.insert(name).inserted {
            if let item = open.first(where: { ChatCopyTick.score($0.title, name) >= 2 }) {
                already.append(item.title.trimmingCharacters(in: .whitespacesAndNewlines))
                continue
            }
            if let item = finished.first(where: { ChatCopyTick.score($0.title, name) >= 2 }) {
                store.setDone(item, false)
                if store.pending.contains(where: { $0.id == item.id }) { putBack.append(item) } else { failed.append(item.title) }
                continue
            }
            let title = titled(name, from: raw)
            if store.add(title: title, listID: list.id, due: nil, hasTime: false) {
                added.append(title)
            } else {
                failed.append(title)
            }
        }

        // Remember what was made, so "take it off" can find it.
        if !added.isEmpty || !putBack.isEmpty {
            await store.load()
            let fresh = store.items(in: .list(list.id))
            let newIDs = added.compactMap { title in
                fresh.filter { item in ChatCopyTick.clean(item.title) == ChatCopyTick.clean(title) && !open.contains(where: { $0.id == item.id }) }
                    .max { ($0.created ?? .distantPast) < ($1.created ?? .distantPast) }?.id
            }
            lastAdded = newIDs + putBack.map(\.id)
            lastListTitle = list.title
            addedAt = Date()
            ChatCopyTick.touchReadList()
        }

        var parts: [String] = []
        if !added.isEmpty { parts.append("Added \(spoken(added)) to \(list.title).") }
        if !putBack.isEmpty {
            let titles = putBack.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) }
            parts.append("Put \(spoken(titles)) back on \(list.title) (\(titles.count == 1 ? "it was" : "they were") ticked off).")
        }
        if !already.isEmpty {
            let verb = already.count == 1 ? "is" : "are"
            parts.append(added.isEmpty && putBack.isEmpty
                ? "\(spoken(already)) \(verb) already on \(list.title)."
                : "\(spoken(already)) \(verb) already on it.")
        }
        if !failed.isEmpty {
            parts.append("I couldn't add \(spoken(failed)). \(store.problem ?? "Reminders didn't let me.")")
        }
        if !added.isEmpty || !putBack.isEmpty {
            let count = store.items(in: .list(list.id)).count
            parts.append(count == 1 ? "That's 1 thing on \(list.title)." : "That's \(count) things on \(list.title).")
        }
        return parts.joined(separator: " ")
    }

    /// "Take it off": ticks off what the last add made, within 10 minutes. Nothing is deleted.
    private static func takeBack() -> String? {
        guard !lastAdded.isEmpty, Date().timeIntervalSince(addedAt) < takeBackLife else { return nil }
        let store = RemindersStore.shared
        let items = store.pending.filter { lastAdded.contains($0.id) }
        lastAdded = []
        guard !items.isEmpty else { return "That's already off \(lastListTitle)." }
        for item in items { store.setDone(item, true) }
        let titles = items.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) }
        return "Took \(spoken(titles)) off \(lastListTitle)."
    }

    // MARK: Words

    /// The name as it was typed when it can be found (so "iPhone charger" keeps its capitals), starting with a capital.
    private static func titled(_ name: String, from raw: String) -> String {
        var title = name
        if let range = raw.range(of: name, options: [.caseInsensitive, .diacriticInsensitive]) {
            title = String(raw[range])
        }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = title.first, first.isLowercase else { return title }
        // "iPhone", "eBay": a lower case letter followed by a capital stays as it is.
        if title.count > 1, title[title.index(after: title.startIndex)].isUppercase { return title }
        return first.uppercased() + title.dropFirst()
    }

    private static func spoken(_ titles: [String]) -> String {
        guard titles.count > 1 else { return titles.first ?? "" }
        return titles.dropLast().joined(separator: ", ") + " and " + (titles.last ?? "")
    }
}

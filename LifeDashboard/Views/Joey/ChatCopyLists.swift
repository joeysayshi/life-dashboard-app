import Foundation

/// Ask Joey "read my lists" (daily feature, 29 Nov, top of Joey's ideas list): Joey names your
/// Reminders lists with how many things are left on each, so you know what to ask for next
/// ("read my Groceries list", Views/Joey/ChatCopyRead.swift). The busiest list comes first, and each
/// one is a numbered line, so the "Copy list" buttons show under the answer and "read number 2"
/// reads that list straight after.
///
/// Words it understands (with or without "Joey", "please", "can you"):
/// - "read my lists", "read me my lists", "what are my lists?", "show me my lists", "list my lists"
/// - "what lists do I have?", "which lists have I got?", "what's on my lists?", "what's left on my lists?"
/// - "how many reminders do I have?", "how much is left on my lists?"
/// - "Reminders lists" / "reminder lists" work the same as "lists"
/// - for 10 minutes after: "read number 2", "read the first one", "read the last one",
///   "what's on the second one?" read that list (through ChatCopyRead, so "tick off milk" follows)
///
/// It's one of Joey's instant commands (JoeyFast, no AI call). It only counts open reminders through
/// RemindersStore, and only while "Let Joey use Reminders" is on (on the Reminders screen). Nothing is
/// changed in Reminders and nothing is sent anywhere; the answer is kept in the chat on this Mac like
/// every answer. Texted requests (TextLink) never come here.
/// Switch in Settings, Joey, "Memory and conversation": "Ask Joey \u{201C}read my lists\u{201D}"
/// (UserDefaults joey.chatCopy.lists, on).
@MainActor
enum ChatCopyLists {
    nonisolated static let key = "joey.chatCopy.lists"
    /// How many times the "say read number 1" hint has been added (shown the first 3 times).
    nonisolated static let hintsKey = "joey.chatCopy.lists.hints"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// How long "read number 2" still means the lists Joey just named.
    static let namedLife: TimeInterval = 10 * 60

    /// The lists Joey named last, in the order he said them (only the ones with something left).
    private static var named: [String] = []
    private static var namedAt: Date = .distantPast

    // MARK: Understanding the request

    /// Everything that asks for all the lists at once (after fillers are taken off).
    private static let phrases: Set<String> = [
        "read my lists", "read me my lists", "read out my lists", "read me out my lists", "read all my lists",
        "what are my lists", "what're my lists", "show me my lists", "show my lists", "list my lists",
        "my lists", "all my lists", "what lists do i have", "what lists have i got", "which lists do i have",
        "which lists have i got", "what lists are there", "what lists have i", "what lists",
        "what's on my lists", "whats on my lists", "what is on my lists", "what's in my lists", "whats in my lists",
        "what's left on my lists", "whats left on my lists", "what is left on my lists",
        "what have i got left on my lists", "what have i got on my lists", "what do i have on my lists",
        "how many reminders do i have", "how many reminders have i got", "how many reminders are left",
        "how much is left on my lists", "how much have i got left on my lists", "how many things are on my lists",
        "how many things are left on my lists", "how are my lists looking",
    ]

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
                         "would you ", "will you ", "ok ", "okay ", "just ", "now ", "so ", "and "] where text.hasPrefix(lead) {
                text = String(text.dropFirst(lead.count)); trimmed = true
            }
            for tail in [" please", " for me", " thanks", " thank you", " joey", " now", " again", " out",
                         " in reminders", " from reminders", " today"] where text.hasSuffix(tail) {
                text = String(text.dropLast(tail.count)); trimmed = true
            }
        }
        return text
            .replacingOccurrences(of: "reminders lists", with: "lists")
            .replacingOccurrences(of: "reminder lists", with: "lists")
    }

    /// True when the request asks for all the lists.
    static func asksForLists(_ raw: String) -> Bool {
        phrases.contains(clean(raw))
    }

    /// "read number 2", "read the first one", "what's on the last one": a place in the lists Joey named
    /// (0 = first, -1 = last); nil for anything else.
    static func followUp(_ raw: String) -> Int? {
        let text = clean(raw)
        for start in ["read me ", "read ", "what's on ", "whats on ", "what is on ", "what's in ", "whats in ",
                      "show me ", "open "] where text.hasPrefix(start) {
            var rest = String(text.dropFirst(start.count))
            for tail in [" list", " on the list"] where rest.hasSuffix(tail) { rest = String(rest.dropLast(tail.count)) }
            // "read 2" alone is too loose; it needs "number", "the …" or "no".
            guard rest.hasPrefix("number ") || rest.hasPrefix("the ") || rest.hasPrefix("no ") else { return nil }
            return ChatCopyTick.place(rest)
        }
        return nil
    }

    // MARK: Answering

    /// Joey's instant answer, or nil when the request isn't one of these (or the switch is off).
    static func instant(_ raw: String) async -> String? {
        guard isOn else { return nil }
        if !named.isEmpty, Date().timeIntervalSince(namedAt) < namedLife, let place = followUp(raw) {
            return await readNamed(place)
        }
        guard asksForLists(raw) else { return nil }
        return await answer()
    }

    /// "Read number 2" after the lists: reads that list the same way as "read my Groceries list".
    private static func readNamed(_ place: Int) async -> String {
        let index = place < 0 ? named.count - 1 : place
        guard named.indices.contains(index) else {
            return named.count == 1
                ? "I only named one list with things left: \(named[0])."
                : "I named \(named.count) lists with things left. Say a number from 1 to \(named.count)."
        }
        let title = named[index]
        guard ChatCopyRead.isOn else {
            return "Turn on \u{201C}Ask Joey to read a Reminders list or note\u{201D} in Settings, Joey, Memory and conversation, and I'll read \(title) out."
        }
        if let read = await ChatCopyRead.instant("read my \(title) list") { return read }
        return "I couldn't open \(title) in Reminders just now. Try \u{201C}read my \(title) list\u{201D}."
    }

    /// The lists, busiest first, with how many are left on each.
    private static func answer() async -> String {
        let store = RemindersStore.shared
        guard store.joeyMayUse else {
            return "I'm not allowed to use Reminders yet. Turn on \u{201C}Let Joey use Reminders\u{201D} on the Reminders screen, then ask again."
        }
        if store.access == .notAsked { await store.requestAccess() }
        guard store.access == .granted else {
            return "Life Dashboard can't see Reminders. Allow it in System Settings, Privacy & Security, Reminders, then ask again."
        }
        await store.load()
        let lists = store.lists
        guard !lists.isEmpty else { return "You don't have any Reminders lists yet." }

        // Two lists with the same name (in different accounts) get the account after them.
        let counts = Dictionary(grouping: lists, by: { $0.title.lowercased() }).mapValues(\.count)
        func name(_ list: ReminderListInfo) -> String {
            (counts[list.title.lowercased()] ?? 0) > 1 && !list.account.isEmpty ? "\(list.title) (\(list.account))" : list.title
        }

        struct Row { var list: ReminderListInfo; var left: Int; var overdue: Int; var today: Int }
        let rows = lists.map { list -> Row in
            let open = store.items(in: .list(list.id))
            return Row(list: list, left: open.count,
                       overdue: open.filter(\.isOverdue).count,
                       today: open.filter { $0.isDueToday && !$0.isOverdue }.count)
        }
        let busy = rows.filter { $0.left > 0 }.sorted {
            $0.left != $1.left ? $0.left > $1.left : $0.list.title.localizedCaseInsensitiveCompare($1.list.title) == .orderedAscending
        }
        let empty = rows.filter { $0.left == 0 }.map { name($0.list) }

        guard !busy.isEmpty else {
            named = []
            return lists.count == 1
                ? "\(name(lists[0])) is your only Reminders list, and there's nothing left on it."
                : "All \(lists.count) of your Reminders lists are done: \(join(empty)). There's nothing left on any of them."
        }

        // Remembered so "read number 2" can follow. The exact title is kept, so ChatCopyRead finds it.
        named = busy.map(\.list.title)
        namedAt = Date()

        let total = busy.reduce(0) { $0 + $1.left }
        let lines = busy.enumerated().map { index, row -> String in
            var line = "\(index + 1). \(name(row.list)): \(row.left) left"
            var extra: [String] = []
            if row.overdue > 0 { extra.append("\(row.overdue) overdue") }
            if row.today > 0 { extra.append("\(row.today) due today") }
            if !extra.isEmpty { line += " (\(extra.joined(separator: ", ")))" }
            return line
        }
        let listWord = lists.count == 1 ? "Reminders list" : "Reminders lists"
        let thingWord = total == 1 ? "thing" : "things"
        var answer = "You have \(lists.count) \(listWord), \(total) \(thingWord) left:\n" + lines.joined(separator: "\n")
        if !empty.isEmpty { answer += "\nNothing left on \(join(empty))." }
        answer += hint(first: busy[0].list.title)
        return answer
    }

    /// "A, B and C".
    private static func join(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
    }

    /// A short hint under the first few answers, so the next words are easy to find.
    private static func hint(first: String) -> String {
        guard ChatCopyRead.isOn else { return "" }
        let shown = UserDefaults.standard.integer(forKey: hintsKey)
        guard shown < 3 else { return "" }
        UserDefaults.standard.set(shown + 1, forKey: hintsKey)
        return "\n\nSay \u{201C}read number 1\u{201D} or \u{201C}read my \(first) list\u{201D} to hear one."
    }
}

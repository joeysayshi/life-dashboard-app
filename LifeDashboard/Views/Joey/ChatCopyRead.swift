import Foundation

/// Ask Joey "read my Groceries list" (daily feature, 29 Nov, top of Joey's ideas list): the other way
/// round from "Send list to Notes or Reminders" (ChatCopySend.swift). Joey reads one of your Reminders
/// lists, or an Apple Note, as a plain "- " list, so the same "Copy list" buttons show under his answer
/// (copy, copy without bullets, send to a new note or into another Reminders list) and
/// "copy that as a list" works on it too.
///
/// Words it understands (with or without "Joey", "please", "can you"):
/// - "read my Groceries list", "read me the shopping list", "read out my Groceries list"
/// - "what's on my Groceries list?", "what's in the packing list?", "show me my Groceries list"
/// - "read my Packing note", "what's in my Ideas note?" (Notes only)
/// - "read my Groceries" / "what's on my Groceries" without "list" only when a Reminders list has that name
///
/// It's one of Joey's instant commands (JoeyFast, no AI call). Reminders lists are tried first
/// (through RemindersStore, and only while "Let Joey use Reminders" is on, on the Reminders screen);
/// then a note whose title matches (through NotesService's AppleScript, so macOS asks once whether
/// Life Dashboard may control Notes). When nothing matches it says nothing and the request goes to
/// Joey's AI as before. Nothing is changed in Reminders or Notes. Like every answer, it's kept in the
/// chat on this Mac. Texted requests (TextLink) never come here, so a list is never read out by text.
/// Switch in Settings, Joey, "Memory and conversation": "Ask Joey to read a Reminders list or note"
/// (UserDefaults joey.chatCopy.read, on).
@MainActor
enum ChatCopyRead {
    nonisolated static let key = "joey.chatCopy.read"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// More lines than this are cut, with "…and 12 more" after them.
    static let maxLines = 40

    enum Kind: Equatable {
        case list   // "… list": a Reminders list first, then a note
        case note   // "… note": Notes only
        case either // no "list" or "note": only an exact Reminders list name
    }

    struct Ask: Equatable {
        var name: String
        var kind: Kind
    }

    // MARK: Understanding the request

    /// How a request to read something can start, longest first so "read me out my" wins over "read my".
    private static let starts: [String] = [
        "read me out my ", "read out my ", "read me my ", "read my ",
        "read me out the ", "read out the ", "read me the ", "read the ",
        "what's on my ", "what is on my ", "whats on my ", "what's in my ", "what is in my ", "whats in my ",
        "what's on the ", "what is on the ", "whats on the ", "what's in the ", "what is in the ", "whats in the ",
        "show me my ", "show my ", "show me the ", "tell me what's on my ", "tell me what's in my ",
    ].sorted { $0.count > $1.count }

    /// Names that are other things Joey already knows how to read, so they're left for the AI.
    private static let notNames: Set<String> = [
        "email", "emails", "mail", "messages", "texts", "calendar", "schedule", "day", "week", "month", "year",
        "last answer", "answer", "reply", "screen", "mind", "notes", "reminders", "lists", "to do", "todo",
    ]

    /// Works out which list or note the request names; nil for anything else.
    static func ask(in raw: String) -> Ask? {
        var text = raw.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: #"[^a-z0-9'&\- ]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        // Friendly words at the start and end don't change what's asked.
        var trimmed = true
        while trimmed {
            trimmed = false
            for lead in ["hey joey ", "joey ", "hey jarvis ", "jarvis ", "please ", "can you ", "could you ",
                         "would you ", "will you ", "ok ", "okay ", "just ", "now "] where text.hasPrefix(lead) {
                text = String(text.dropFirst(lead.count)); trimmed = true
            }
            for tail in [" please", " for me", " thanks", " thank you", " joey", " now", " out", " again",
                         " in reminders", " from reminders", " in notes", " from notes"] where text.hasSuffix(tail) {
                text = String(text.dropLast(tail.count)); trimmed = true
            }
        }
        guard let start = starts.first(where: { text.hasPrefix($0) }) else { return nil }
        var name = String(text.dropFirst(start.count)).trimmingCharacters(in: .whitespaces)
        var kind = Kind.either
        if name.hasSuffix(" list") {
            kind = .list; name = String(name.dropLast(" list".count))
        } else if name.hasSuffix(" note") {
            kind = .note; name = String(name.dropLast(" note".count))
        }
        name = name.trimmingCharacters(in: .whitespaces)
        let words = name.split(separator: " ")
        guard !name.isEmpty, words.count <= 5, !notNames.contains(name) else { return nil }
        return Ask(name: name, kind: kind)
    }

    /// How close a title is to the name asked for: 3 exact, 2 the same give or take "list" or a
    /// plural "s", 1 one contains the other, 0 not at all.
    static func score(_ title: String, _ name: String) -> Int {
        let t = title.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if t == name { return 3 }
        let bare = t.hasSuffix(" list") ? String(t.dropLast(" list".count)) : t
        if bare == name || bare + "s" == name || name + "s" == bare { return 2 }
        if name.count >= 3, t.contains(name) { return 1 }
        if bare.count >= 3, name.contains(bare) { return 1 }
        return 0
    }

    // MARK: Answering

    /// Joey's instant answer, or nil when the request isn't one of these, nothing matches, or the switch is off.
    static func instant(_ raw: String) async -> String? {
        guard isOn, let ask = ask(in: raw) else { return nil }
        if ask.kind != .note, let answer = await fromReminders(ask) { return answer }
        if ask.kind != .either, let answer = await fromNotes(ask) { return answer }
        return nil
    }

    /// A Reminders list with that name, read as "- " lines (open reminders only, in Reminders' order).
    private static func fromReminders(_ ask: Ask) async -> String? {
        let store = RemindersStore.shared
        guard store.joeyMayUse else { return nil }
        // Only ask macOS for Reminders access when "list" was actually said.
        if store.access == .notAsked, ask.kind == .list { await store.requestAccess() }
        guard store.access == .granted else { return nil }
        await store.load()
        let needed = ask.kind == .either ? 2 : 1
        let ranked = store.lists
            .map { (list: $0, score: score($0.title, ask.name)) }
            .filter { $0.score >= needed }
            .sorted { $0.score > $1.score }
        guard let found = ranked.first?.list else { return nil }
        let open = store.items(in: .list(found.id))
        // So "tick off milk" or "I got the eggs" can follow (Views/Joey/ChatCopyTick.swift).
        ChatCopyTick.remember(listID: found.id, title: found.title, order: open.prefix(maxLines).map(\.id))
        guard !open.isEmpty else {
            return "\(found.title) is all done. There's nothing left on it."
        }
        let lines = open.prefix(maxLines).map { item -> String in
            var line = "- " + item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if let due = item.due {
                let when = item.hasTime
                    ? due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
                    : due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                line += " (\(item.isOverdue ? "overdue, " : "")\(when))"
            }
            return line
        }
        var answer = "\(found.title), \(open.count) to do:\n" + lines.joined(separator: "\n")
        if open.count > maxLines { answer += "\n\u{2026}and \(open.count - maxLines) more in Reminders." }
        if open.count == 1 { answer = "\(found.title) has one thing left: \(open[0].title)." }
        answer += ChatCopyTick.hint()
        return answer
    }

    /// A note whose title matches, read as "- " lines (its first line, the title, left out).
    private static func fromNotes(_ ask: Ask) async -> String? {
        let notes = NotesService.shared
        // The Notes screen's list is reused when it's recent; otherwise it's read again.
        if notes.loadedAt == nil || Date().timeIntervalSince(notes.loadedAt ?? .distantPast) > 600 {
            await notes.refresh()
        }
        if notes.loadedAt == nil {
            // Notes couldn't be read (usually macOS hasn't allowed it yet). Only say so when a note was asked for.
            return ask.kind == .note
                ? "I can't read Notes yet. Allow Life Dashboard to control Notes in System Settings, Privacy & Security, Automation, then ask again."
                : nil
        }
        // Notes is already sorted newest first, so the newest of equally good matches wins.
        let ranked = notes.notes
            .map { (note: $0, score: score($0.title, ask.name)) }
            .filter { $0.score >= 1 }
        guard let best = ranked.map({ $0.score }).max(), let found = ranked.first(where: { $0.score == best })?.note else {
            return ask.kind == .note ? "I couldn't find a note called \u{201C}\(ask.name)\u{201D}." : nil
        }
        let result = await Shell.appleScript("tell application \"Notes\" to get plaintext of note id \(Shell.quoted(found.id))", timeout: 30)
        guard result.ok else {
            return "I found \(found.title) in Notes but couldn't read it. \(NotesService.explain(result.error))"
        }
        var body = result.text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        // Notes puts the title in as the first line.
        if let first = body.first, first.lowercased() == found.title.lowercased() { body.removeFirst() }
        guard !body.isEmpty else { return "\(found.title) in Notes is empty." }
        let lines = body.prefix(maxLines).map { line -> String in
            // Lines that are already bulleted or numbered stay as they are.
            ChatCopy.isListLine(line) && !line.contains(": ") ? line : "- " + line
        }
        var answer = "\(found.title), from Notes:\n" + lines.joined(separator: "\n")
        if body.count > maxLines { answer += "\n\u{2026}and \(body.count - maxLines) more lines in the note." }
        if body.count == 1 { answer = "\(found.title) in Notes says: \(body[0])" }
        return answer
    }
}

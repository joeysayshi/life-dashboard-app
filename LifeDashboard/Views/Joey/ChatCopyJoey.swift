import Foundation

/// Ask Joey "copy that as a list" (daily feature, 29 Nov, top of Joey's ideas list): copies just the
/// list from Joey's last answer, the same as the "Copy list" button under it (Views/Joey/ChatCopy.swift),
/// typed or out loud, anywhere Joey listens (the Joey screen, full-screen Joey, Hey Joey, the ⌘K box).
///
/// Words it understands (with or without "Joey", "please", "can you"):
/// - "copy that as a list", "copy the list", "copy that list", "copy just the list", "copy the list again"
/// - "…without bullets", "…with no bullets", "copy it as a plain list": the list without "- " or "1. "
/// - "copy your last answer", "copy what you just said", "copy the whole answer": all of it
///
/// It's one of Joey's instant commands (JoeyFast, no AI call), so it takes a blink. Plain "copy that"
/// still means ⌘C, as before: it only answers when "list" or a whole-answer phrase is in the request.
/// It reads the chat already on this Mac (AppStore chat) and only writes to this Mac's clipboard;
/// nothing is stored, synced or sent anywhere. Switch: Settings, Joey, "Memory and conversation",
/// "Ask Joey “copy that as a list”" (UserDefaults joey.chatCopy.ask, on).
@MainActor
enum ChatCopyJoey {
    nonisolated static let key = "joey.chatCopy.ask"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    enum Ask: Equatable {
        case list(bullets: Bool)
        case whole
    }

    /// Words that may sit around "list" in a request ("copy just the list from your last answer").
    private static let listWords: Set<String> = [
        "that", "this", "it", "those", "them", "the", "a", "as", "just", "only", "your", "last", "list",
        "again", "from", "answer", "reply", "plain", "without", "with", "no", "bullets", "bullet", "points",
        "numbers", "out", "of", "one", "up", "into", "my", "clipboard", "to", "on",
    ]

    /// Ways of asking for the whole of the last answer.
    private static let wholePhrases: Set<String> = [
        "your last answer", "your answer", "your last reply", "your reply", "the whole answer",
        "that whole answer", "the whole thing", "all of that", "what you said", "what you just said",
        "that answer", "the answer", "your whole answer", "the last answer", "everything you said",
    ]

    /// Works out whether the request asks to copy Joey's last list or answer; nil for anything else.
    static func ask(in raw: String) -> Ask? {
        var text = raw.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: #"[^a-z' ]+"#, with: " ", options: .regularExpression)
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
            for tail in [" please", " for me", " thanks", " thank you", " joey", " now"] where text.hasSuffix(tail) {
                text = String(text.dropLast(tail.count)); trimmed = true
            }
        }
        guard text.hasPrefix("copy ") else { return nil }
        let rest = String(text.dropFirst("copy ".count))
        if wholePhrases.contains(rest) { return .whole }
        let words = rest.split(separator: " ").map(String.init)
        guard words.contains("list"), words.count <= 10, words.allSatisfy({ listWords.contains($0) }) else { return nil }
        let plain = rest.contains("without") || rest.contains("no bullet") || rest.contains("no numbers") || words.contains("plain")
        return .list(bullets: !plain)
    }

    /// The start of this command's own answers, so asking twice still finds Joey's real answer.
    private static let ownStarts = ["Copied the list", "Copied your last answer", "Copied my last answer",
                                    "My last answer didn't have a list", "There's nothing from me to copy"]

    /// Joey's most recent answer in the chat, skipping this command's own replies.
    private static func lastAnswer() -> String? {
        for line in AppStore.shared.data.chat.reversed() where line.role == .joey {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty || ownStarts.contains(where: { text.hasPrefix($0) }) { continue }
            return text
        }
        return nil
    }

    /// Joey's instant answer, or nil when the request isn't one of these (or the switch is off).
    static func instant(_ raw: String) -> String? {
        guard isOn, let ask = ask(in: raw) else { return nil }
        guard let answer = lastAnswer() else {
            return "There's nothing from me to copy yet. Ask me something first."
        }
        switch ask {
        case .whole:
            ChatCopy.copy(answer)
            return "Copied my last answer. Paste it anywhere."
        case .list(let bullets):
            guard let list = ChatCopy.list(in: answer) else {
                return "My last answer didn't have a list in it. Say \u{201C}copy your last answer\u{201D} to copy all of it."
            }
            ChatCopy.copy(ChatCopy.listText(list, bullets: bullets))
            let lines = list.count == 1 ? "1 line" : "\(list.count) lines"
            return bullets ? "Copied the list, \(lines). Paste it anywhere."
                           : "Copied the list without bullets, \(lines)."
        }
    }
}

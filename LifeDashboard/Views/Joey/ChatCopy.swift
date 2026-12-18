import SwiftUI
import AppKit

/// "Copy list" under Joey's answers in the chat (daily feature, 28 Nov, top of Joey's ideas list).
/// When an answer has a list in it (top songs, week by week, month by month, tasks, anything with
/// "- ", "1. " or "Jan: …" lines), a small "Copy list" button sits under it, so the list can be pasted
/// into a message or note without asking Joey to "copy that". Right-click it to copy the list without
/// the bullets, or the whole answer.
/// Shown on the Joey screen, in full-screen Joey's Conversation panel and under the welcome screen's Ask Joey.
/// Switches in Settings, Joey, "Memory and conversation": "Copy list under Joey's lists"
/// (UserDefaults joey.chatCopy, on) and "Copy under every answer" (joey.chatCopy.every, off).
enum ChatCopy {
    static let key = "joey.chatCopy"
    static let everyKey = "joey.chatCopy.every"
    /// "Copy list" in full-screen Joey's reply line at the bottom too (29 Nov), on by default.
    static let replyLineKey = "joey.chatCopy.replyLine"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var everyAnswer: Bool { UserDefaults.standard.object(forKey: everyKey) as? Bool ?? false }

    /// The list in an answer: the longest run of two or more list lines, or nil when there isn't one.
    /// Blank lines between items keep the list going; any other line ends it.
    static func list(in text: String) -> [String]? {
        var best: [String] = []
        var run: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if isListLine(line) {
                run.append(line)
            } else {
                if run.count > best.count { best = run }
                run = []
            }
        }
        if run.count > best.count { best = run }
        return best.count >= 2 ? best : nil
    }

    /// "- Milk", "• Milk", "1. Milk", "2) Milk", or a short label and a colon ("Jan: Holocene by Bon Iver (6 plays)").
    static func isListLine(_ line: String) -> Bool {
        for marker in ["- ", "• ", "* ", "– ", "— "] where line.hasPrefix(marker) { return true }
        if line.range(of: #"^\d{1,2}[.)]\s"#, options: .regularExpression) != nil { return true }
        if line.range(of: #"^\*{0,2}[A-Za-z0-9][^:.!?]{0,24}:\*{0,2}\s+\S"#, options: .regularExpression) != nil { return true }
        return false
    }

    /// The line without its bullet or number (and without ** bold marks).
    static func plain(_ line: String) -> String {
        var text = line
        if let marker = text.range(of: #"^([-•*–—]|\d{1,2}[.)])\s+"#, options: .regularExpression) {
            text.removeSubrange(marker)
        }
        return text.replacingOccurrences(of: "**", with: "")
    }

    static func listText(_ lines: [String], bullets: Bool) -> String {
        (bullets ? lines.map { $0.replacingOccurrences(of: "**", with: "") } : lines.map(plain)).joined(separator: "\n")
    }

    static func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }
}

/// The buttons under one of Joey's answers. Nothing shows when the answer has no list
/// (unless "Copy under every answer" is on) or when the switch is off.
struct ChatCopyButtons: View {
    enum Look { case classic, jarvis }

    var text: String
    var look: Look = .classic
    /// Only the "Copy list" button (the welcome screen already has its own "Copy answer").
    var listOnly = false
    /// The start of the hand-gesture target's id, so the same answer can have buttons in two places
    /// (the Conversation panel and the reply line at the bottom of full-screen Joey).
    var targetID = "chat.copy"

    @AppStorage(ChatCopy.key) private var isOn = true
    @AppStorage(ChatCopy.everyKey) private var everyAnswer = false
    @State private var copied: String?

    var body: some View {
        let list = ChatCopy.list(in: text)
        if isOn, list != nil || (everyAnswer && !listOnly) {
            HStack(spacing: look == .jarvis ? 16 : 12) {
                if let list {
                    button("list", title: "Copy list", detail: "\(list.count) lines") {
                        ChatCopy.copy(ChatCopy.listText(list, bullets: true))
                    }
                    .help("Copy just the list (\(list.count) lines), to paste into a message or note. Right-click for more.")
                    .contextMenu { menu(list) }
                }
                if everyAnswer && !listOnly {
                    button("all", title: "Copy", detail: nil) { ChatCopy.copy(text) }
                        .help("Copy Joey's whole answer")
                        .contextMenu { menu(list) }
                }
            }
        }
    }

    @ViewBuilder
    private func menu(_ list: [String]?) -> some View {
        if let list {
            Button("Copy the list") { mark("list"); ChatCopy.copy(ChatCopy.listText(list, bullets: true)) }
            Button("Copy the list without bullets") { mark("list"); ChatCopy.copy(ChatCopy.listText(list, bullets: false)) }
        }
        Button("Copy the whole answer") { mark(list == nil ? "all" : "list"); ChatCopy.copy(text) }
        // Send the list to a new Apple Note or into Reminders (29 Nov), in ChatCopySend.swift.
        if let list {
            ChatCopySendMenu(list: list, answer: text)
        }
    }

    @ViewBuilder
    private func button(_ id: String, title: String, detail: String?, action: @escaping () -> Void) -> some View {
        let done = copied == id
        switch look {
        case .classic:
            Button {
                action()
                mark(id)
            } label: {
                Label(done ? "Copied" : title, systemImage: done ? "checkmark" : "doc.on.doc")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(done ? Theme.accent : Color.secondary)
            .accessibilityLabel(done ? "Copied" : (detail.map { "\(title), \($0)" } ?? title))
        case .jarvis:
            Button {
                action()
                mark(id)
            } label: {
                Label(done ? "COPIED" : title.uppercased(), systemImage: done ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.plain)
            .font(JarvisStyle.label(9))
            .foregroundStyle(done ? JarvisStyle.text : JarvisStyle.cyan)
            .accessibilityLabel(done ? "Copied" : (detail.map { "\(title), \($0)" } ?? title))
            .gestureTarget("\(targetID).\(id).\(text.hashValue)", title: title) { action(); mark(id) }
        }
    }

    /// A tick for two seconds after copying.
    private func mark(_ id: String) {
        copied = id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if copied == id { copied = nil }
        }
    }
}

/// The switches, in Settings, Joey, "Memory and conversation".
struct ChatCopySettings: View {
    @AppStorage(ChatCopy.key) private var isOn = true
    @AppStorage(ChatCopy.everyKey) private var everyAnswer = false
    @AppStorage(ChatCopy.replyLineKey) private var replyLine = true
    @AppStorage(ChatCopyJoey.key) private var askToCopy = true
    @AppStorage(ChatCopySend.key) private var sendList = true
    @AppStorage(ChatCopyRead.key) private var readList = true
    @AppStorage(ChatCopyTick.key) private var tickList = true
    @AppStorage(ChatCopyLists.key) private var readLists = true
    @AppStorage(ChatCopyAdd.key) private var addList = true
    @AppStorage(ChatCopyDue.key) private var dueToday = true
    @AppStorage(ChatCopyMove.key) private var moveDue = true
    @AppStorage(ChatCopyTomorrow.key) private var tomorrowAsk = true

    var body: some View {
        Toggle("\u{201C}Copy list\u{201D} under Joey\u{2019}s lists", isOn: $isOn)
            .help("When Joey's answer has a list (top songs, week by week, tasks), a small Copy list button shows under it on the Joey screen, in full-screen Joey and on the welcome screen. Right-click it to copy without bullets or copy the whole answer.")
        if isOn {
            Toggle("\u{201C}Copy\u{201D} under every answer too", isOn: $everyAnswer)
                .help("Also show a Copy button under answers that have no list.")
            Toggle("\u{201C}Copy list\u{201D} in full-screen Joey\u{2019}s reply line too", isOn: $replyLine)
                .help("In full-screen Joey, a COPY LIST button shows beside his latest answer at the bottom of the screen once he has finished saying it, so the list can be copied without opening the Conversation panel.")
        }
        if isOn {
            Toggle("Send lists to Notes or Reminders", isOn: $sendList)
                .help("Right-click Copy list under one of Joey's answers to put the list into a new Apple Note, or add each line as a reminder in your default list or any list you pick.")
        }
        Toggle("Ask Joey \u{201C}copy that as a list\u{201D}", isOn: $askToCopy)
            .help("Say or type \u{201C}copy that as a list\u{201D}, \u{201C}copy the list without bullets\u{201D} or \u{201C}copy your last answer\u{201D} and Joey copies it from his last answer straight away, with no AI call. Plain \u{201C}copy that\u{201D} still means \u{2318}C.")
        Toggle("Ask Joey to read a Reminders list or note", isOn: $readList)
            .help("Say or type \u{201C}read my Groceries list\u{201D}, \u{201C}what\u{2019}s on my shopping list?\u{201D} or \u{201C}read my Packing note\u{201D} and Joey reads it straight away as a list, with Copy list under it. Reminders lists need \u{201C}Let Joey use Reminders\u{201D} on the Reminders screen.")
        Toggle("Ask Joey \u{201C}read my lists\u{201D}", isOn: $readLists)
            .help("Say or type \u{201C}read my lists\u{201D} or \u{201C}what lists do I have?\u{201D} and Joey names your Reminders lists straight away, busiest first, with how many things are left (and overdue) on each. Then \u{201C}read number 2\u{201D} reads that list. Needs \u{201C}Let Joey use Reminders\u{201D} on the Reminders screen.")
        Toggle("Ask Joey \u{201C}what\u{2019}s due today?\u{201D}", isOn: $dueToday)
            .help("Say or type \u{201C}what\u{2019}s due today?\u{201D}, \u{201C}what\u{2019}s overdue?\u{201D}, \u{201C}what\u{2019}s due tomorrow?\u{201D} or \u{201C}\u{2026}this week?\u{201D} and Joey reads out your Tasks and Reminders that are due, overdue first, as a numbered list. Then \u{201C}tick off number 2\u{201D} ticks it off and \u{201C}put it back\u{201D} undoes it. Reminders need \u{201C}Let Joey use Reminders\u{201D} on the Reminders screen.")
        if dueToday {
            Toggle("Move things after \u{201C}what\u{2019}s due today?\u{201D}", isOn: $moveDue)
                .help("After Joey reads out what's due, say or type \u{201C}move number 2 to tomorrow\u{201D}, \u{201C}push the dentist to Friday\u{201D}, \u{201C}push it back a day\u{201D} or \u{201C}move everything to tomorrow\u{201D} and its due date changes in Tasks or Reminders straight away. \u{201C}Move it back\u{201D} undoes it.")
            Toggle("Ask Joey \u{201C}what\u{2019}s on tomorrow?\u{201D}", isOn: $tomorrowAsk)
                .help("Say or type \u{201C}what\u{2019}s on tomorrow?\u{201D} or \u{201C}what does tomorrow look like?\u{201D} and Joey tells you tomorrow\u{2019}s first calendar event, then reads what\u{2019}s due tomorrow as a numbered list. Straight after, \u{201C}move number 2 to today\u{201D}, \u{201C}tick off number 1\u{201D} or \u{201C}add milk for tomorrow\u{201D} work, and \u{201C}take it off\u{201D} undoes an add. Calendar is only read when it\u{2019}s already allowed.")
        }
        if readList {
            Toggle("Tick things off after Joey reads a list", isOn: $tickList)
                .help("After Joey reads a Reminders list, say or type \u{201C}tick off milk\u{201D}, \u{201C}I got the eggs and bread\u{201D} or \u{201C}tick off number 2\u{201D} and it's ticked in Reminders straight away. \u{201C}Put it back\u{201D} undoes it.")
            Toggle("Add things after Joey reads a list", isOn: $addList)
                .help("After Joey reads a Reminders list, say or type \u{201C}add bread\u{201D}, \u{201C}put cheese on it too\u{201D} or \u{201C}add bread, cheese and milk\u{201D} and it goes on that same list straight away. Things already on it aren't added twice, and \u{201C}take it off\u{201D} takes the last add back.")
        }
    }
}

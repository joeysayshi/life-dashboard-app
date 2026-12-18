import SwiftUI
import AppKit

/// "Send list to Notes or Reminders" (daily feature, 29 Nov, top of Joey's ideas list).
/// In the right-click menu of the "Copy list" button under Joey's answers, the list can go straight
/// into a new Apple Note (as bullets, titled from the line above the list) or into Reminders as one
/// reminder per line, in your default list or any list you pick.
/// Notes goes through AppleScript (macOS asks once whether Life Dashboard may control Notes);
/// Reminders goes through RemindersStore, which asks for Reminders access the first time.
/// Everything stays in Apple's apps on this Mac (and iCloud, the way Notes and Reminders always sync).
/// Switch in Settings, Joey, "Memory and conversation": "Send lists to Notes or Reminders"
/// (UserDefaults joey.chatCopy.send, on).
enum ChatCopySend {
    static let key = "joey.chatCopy.send"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// More than this many lines is almost certainly not a to-do list, so only the first ones are added.
    static let maxReminders = 40

    /// A title for the note: the line just before the list when it ends with a colon
    /// ("Your top songs each month:"), otherwise "List from Joey, 29 Nov".
    static func title(for list: [String], in text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if let first = list.first, let index = lines.firstIndex(of: first), index > 0 {
            let above = lines[index - 1].replacingOccurrences(of: "**", with: "")
            if above.hasSuffix(":"), !ChatCopy.isListLine(above) {
                var heading = String(above.dropLast()).trimmingCharacters(in: .whitespaces)
                if heading.count > 80 { heading = String(heading.prefix(79)) + "\u{2026}" }
                if !heading.isEmpty { return heading }
            }
        }
        return "List from Joey, \(Date().formatted(.dateTime.day().month(.abbreviated)))"
    }

    /// The note's body as Notes' HTML: the title as a heading, then the list as bullets.
    @MainActor
    static func noteHTML(title: String, lines: [String]) -> String {
        let items = lines.map { "<li>\(NotesService.html(ChatCopy.plain($0)))</li>" }.joined()
        return "<h1>\(NotesService.html(title))</h1><ul>\(items)</ul>"
    }

    /// Makes a new note in your default Notes folder with the list in it.
    @MainActor
    static func toNotes(_ list: [String], answer: String) async {
        let heading = ChatCopySend.title(for: list, in: answer)
        let body = noteHTML(title: heading, lines: list)
        let result = await Shell.appleScript("tell application \"Notes\" to make new note with properties {body:\(Shell.quoted(body))}", timeout: 30)
        if result.ok {
            LauncherHUD.show("Sent to Notes: \(heading)", symbol: "note.text")
            // So the Notes screen shows the new note next time it's opened.
            Task { await NotesService.shared.refresh() }
        } else if result.error.contains("-1743") || result.error.lowercased().contains("not authorized") {
            LauncherHUD.show("Allow Life Dashboard to use Notes in Privacy & Security, Automation", symbol: "exclamationmark.triangle.fill")
        } else {
            LauncherHUD.show("Couldn't make the note", symbol: "exclamationmark.triangle.fill")
        }
    }

    /// Adds one reminder per line (without its bullet) to a Reminders list, or the default list when
    /// listID is nil. Asks for Reminders access first if it hasn't been allowed yet.
    @MainActor
    static func toReminders(_ list: [String], listID: String?) async {
        let store = RemindersStore.shared
        if store.access == .notAsked { await store.requestAccess() }
        guard store.access == .granted else {
            LauncherHUD.show("Allow Reminders for Life Dashboard in Privacy & Security", symbol: "exclamationmark.triangle.fill")
            return
        }
        let titles = list.map(ChatCopy.plain)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(maxReminders)
        var added = 0
        for title in titles where store.add(title: title, listID: listID, due: nil, hasTime: false) {
            added += 1
        }
        let target = (listID ?? store.defaultListID).flatMap { store.list($0)?.title } ?? "Reminders"
        if added == 0 {
            LauncherHUD.show("Couldn't add to \(target)", symbol: "exclamationmark.triangle.fill")
        } else {
            LauncherHUD.show("Added \(added) reminder\(added == 1 ? "" : "s") to \(target)", symbol: "checklist")
        }
    }
}

/// The extra items in the "Copy list" right-click menu: a new note, or reminders in a chosen list.
struct ChatCopySendMenu: View {
    var list: [String]
    var answer: String

    @AppStorage(ChatCopySend.key) private var isOn = true
    @ObservedObject private var reminders = RemindersStore.shared

    var body: some View {
        if isOn {
            Divider()
            Button("Send the list to a new note") {
                Task { await ChatCopySend.toNotes(list, answer: answer) }
            }
            let count = min(list.count, ChatCopySend.maxReminders)
            let label = "Add as \(count) reminder\(count == 1 ? "" : "s")"
            if reminders.access == .granted {
                let lists = reminders.lists.filter(\.canEdit)
                Menu(label) {
                    let defaultID = reminders.defaultListID
                    Button("In \(defaultID.flatMap { reminders.list($0)?.title } ?? "your default list")") {
                        Task { await ChatCopySend.toReminders(list, listID: nil) }
                    }
                    let others = lists.filter { $0.id != defaultID }
                    if !others.isEmpty {
                        Divider()
                        ForEach(others) { item in
                            Button(item.title) {
                                Task { await ChatCopySend.toReminders(list, listID: item.id) }
                            }
                        }
                    }
                }
            } else {
                Button(label + "\u{2026}") {
                    Task { await ChatCopySend.toReminders(list, listID: nil) }
                }
            }
        }
    }
}

import SwiftUI
import AppKit

// MARK: - Tasks screen extras (overnight, 12–13 Dec)

/// Small things for the Tasks screen:
/// - Date words when adding: "Call the bank tomorrow", "Pay rent on friday", "Dentist 20 dec" are added
///   due on that day, with the date words taken off the title (only when they're at the end, read by the
///   Mac's own date reader). Switch tasks.dateWords (on), in Settings, General, "Tasks".
/// - A search field in the header that narrows every section to tasks whose title or notes match.
/// - "Move all to today" on the Overdue panel.
/// - "Copy as a list" on each panel's count (right-click), for pasting into a message or a note.
/// - Right-click a task for Duplicate, Copy Title, and two more due dates: "In 2 days" and "This weekend".
/// - A small note icon on tasks that have notes (hover to read them).
/// Nothing goes online; tasks are saved where they always are.
@MainActor
enum TasksMore {
    static let dateWordsKey = "tasks.dateWords"
    static var readsDates: Bool { UserDefaults.standard.object(forKey: dateWordsKey) as? Bool ?? true }

    /// "Call the bank tomorrow" → ("Call the bank", tomorrow). Nil date when there are no date words at the end.
    static func split(_ text: String, now: Date = Date()) -> (title: String, due: Date?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard readsDates, trimmed.count >= 3,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return (trimmed, nil) }
        let whole = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = detector.matches(in: trimmed, range: whole).last, let date = match.date,
              let range = Range(match.range, in: trimmed) else { return (trimmed, nil) }
        // Only date words at the very end ("…tomorrow", "…on friday", "…by 20 dec").
        let after = trimmed[range.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " .!,"))
        guard after.isEmpty else { return (trimmed, nil) }
        // A time on its own ("Meet Sam at 5pm") stays part of the title.
        let words = trimmed[range].lowercased()
        if Day.isSameDay(date, now), !words.contains("today"), !words.contains("tonight") { return (trimmed, nil) }
        var title = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        for joiner in [" on", " by", " due", " at", " for", ","] where title.lowercased().hasSuffix(joiner) {
            title = String(title.dropLast(joiner.count)).trimmingCharacters(in: .whitespaces)
        }
        guard title.count >= 2 else { return (trimmed, nil) }
        // A date that's already gone this year ("20 jan" in December) means next year.
        var due = date
        if Day.start(due) < Day.start(now), trimmed.range(of: #"\b\d{4}\b"#, options: .regularExpression) == nil {
            due = Calendar.current.date(byAdding: .year, value: 1, to: due) ?? due
        }
        return (title, due)
    }

    /// The next Saturday (today if it's Saturday).
    static func thisWeekend(_ now: Date = Date()) -> Date {
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: now)   // 1 = Sunday … 7 = Saturday
        let ahead = (7 - weekday + 7) % 7
        return Day.adding(ahead, to: now)
    }

    static func copyList(_ title: String, _ tasks: [TaskItem]) {
        let lines = tasks.map { "- " + $0.title }
        Paste.copy("\(title)\n" + lines.joined(separator: "\n"), message: "Copied \(tasks.count) task\(tasks.count == 1 ? "" : "s")")
    }

    static func matches(_ task: TaskItem, _ search: String) -> Bool {
        let s = search.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return true }
        return task.title.localizedCaseInsensitiveContains(s) || task.notes.localizedCaseInsensitiveContains(s)
    }
}

/// Settings, General, "Tasks".
struct TasksMoreSettings: View {
    @AppStorage(TasksMore.dateWordsKey) private var dateWords = true

    var body: some View {
        Toggle("Read dates at the end of new tasks (\u{201C}Call the bank tomorrow\u{201D})", isOn: $dateWords)
        Text("The date words are taken off the title and the task is due that day. Works on the Tasks screen.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

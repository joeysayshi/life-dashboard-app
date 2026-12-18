import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Journal extras (overnight, 12–13 Dec)

/// Small things for the Journal screen:
/// - Word count under Notes ("212 words · about 1 min to read").
/// - Buttons on the Notes panel: add the time ("9:42 pm: "), copy the whole day as text, and export
///   every journal day to one Markdown file you pick where to save.
/// - A writing prompt in the empty Notes box (a different one each day) instead of the plain hint.
///   Switch journal.prompts (on), in Settings, General, "Journal".
/// - "On this day": what you wrote a month, six months and a year (or more) ago on this date, when there
///   is anything (journal.onThisDay, on).
/// - "Search the journal": finds days whose notes or good thing have the words you type.
/// Everything stays on this Mac (the export goes only where you save it).
enum JournalMore {
    static let promptsKey = "journal.prompts"
    static let onThisDayKey = "journal.onThisDay"

    static let prompts = [
        "What surprised you today?", "What would you do differently if today happened again?",
        "Who made your day better, and how?", "What did you learn today?", "What drained your energy, and what gave it back?",
        "What's one thing you're looking forward to?", "What did you put off, and why?", "What made you laugh?",
        "What's on your mind that you haven't said out loud?", "What went well that you didn't plan?",
        "Where did your time actually go today?", "What would make tomorrow great?", "What are you proud of this week?",
        "What's a small win from today?", "What was the hardest part of the day?", "What did you notice outside today?",
        "What are you grateful for that you usually take for granted?", "What conversation stuck with you?",
        "If today had a title, what would it be?", "What's one habit that helped today?", "What do you want to remember about today?"
    ]

    /// The same prompt all day, a different one tomorrow.
    static func prompt(for date: Date) -> String {
        let day = Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0
        return prompts[day % prompts.count]
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    /// One day as plain text, for copying.
    static func text(of log: DayLog, on date: Date) -> String {
        var lines = [date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())]
        if let mood = log.mood { lines.append("Mood: \(Mood.name(mood))") }
        if let energy = log.energy { lines.append("Energy: \(energy) of 5") }
        if let sleep = log.sleepHours { lines.append("Sleep: \(String(format: "%.1f", sleep)) h") }
        if !log.note.isEmpty { lines.append(""); lines.append(log.note) }
        if !log.gratitude.isEmpty { lines.append(""); lines.append("One good thing: \(log.gratitude)") }
        return lines.joined(separator: "\n")
    }

    /// Every day with something written, oldest first, as Markdown.
    @MainActor
    static func exportAll() {
        let store = AppStore.shared
        let days = store.data.days.keys.sorted().compactMap { key -> (Date, DayLog)? in
            guard let date = Day.date(fromKey: key), let log = store.data.days[key], log.hasJournal else { return nil }
            return (date, log)
        }
        guard !days.isEmpty else {
            LauncherHUD.show("Nothing written in the journal yet", symbol: "book.closed")
            return
        }
        var out = "# Journal\n"
        for (date, log) in days {
            out += "\n## " + date.formatted(.dateTime.weekday(.wide).day().month(.wide).year()) + "\n\n"
            var facts: [String] = []
            if let mood = log.mood { facts.append("Mood: \(Mood.name(mood))") }
            if let energy = log.energy { facts.append("Energy: \(energy)/5") }
            if let sleep = log.sleepHours { facts.append("Sleep: \(String(format: "%.1f", sleep)) h") }
            if !facts.isEmpty { out += "*" + facts.joined(separator: " · ") + "*\n\n" }
            if !log.note.isEmpty { out += log.note + "\n\n" }
            if !log.gratitude.isEmpty { out += "**One good thing:** " + log.gratitude + "\n" }
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "Journal \(Date().formatted(.dateTime.year().month(.twoDigits).day(.twoDigits))).md"
        panel.message = "Save every journal day (\(days.count)) as one Markdown file."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try out.write(to: url, atomically: true, encoding: .utf8)
            LauncherHUD.show("Saved \(days.count) days", symbol: "square.and.arrow.down")
        } catch {
            LauncherHUD.show("Couldn't save the file", symbol: "exclamationmark.triangle")
        }
    }
}

/// The Notes panel's buttons: time stamp, copy the day, export.
struct JournalNotesButtons: View {
    var log: Binding<DayLog>
    var date: Date

    var body: some View {
        HStack(spacing: 10) {
            if Day.isSameDay(date, Date()) {
                Button {
                    let stamp = Date().formatted(date: .omitted, time: .shortened) + ": "
                    let note = log.wrappedValue.note
                    log.wrappedValue.note = note.isEmpty ? stamp : (note.hasSuffix("\n") ? note + stamp : note + "\n\n" + stamp)
                } label: { Image(systemName: "clock.badge") }
                .help("Add the time to the end of your notes")
            }
            Button {
                Paste.copy(JournalMore.text(of: log.wrappedValue, on: date), message: "Copied the day")
            } label: { Image(systemName: "doc.on.doc") }
            .help("Copy this day as text")
            .disabled(!log.wrappedValue.hasJournal)
            Button { JournalMore.exportAll() } label: { Image(systemName: "square.and.arrow.up") }
                .help("Export every journal day to a Markdown file")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }
}

/// Under the Notes box: words and reading time.
struct JournalWordCount: View {
    var text: String

    var body: some View {
        let words = JournalMore.wordCount(text)
        if words > 0 {
            Text("\(words) word\(words == 1 ? "" : "s") · about \(max(1, Int((Double(words) / 230).rounded(.up)))) min to read")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}

/// The empty Notes box's hint: today's prompt, or the plain hint with prompts switched off.
struct JournalPromptHint: View {
    @AppStorage(JournalMore.promptsKey) private var prompts = true
    var date: Date

    var body: some View {
        Text(prompts ? JournalMore.prompt(for: date) : "What happened, what you noticed, what you'd change.")
    }
}

/// What you wrote on this date before.
struct JournalOnThisDayPanel: View {
    @EnvironmentObject var store: AppStore
    @AppStorage(JournalMore.onThisDayKey) private var isOn = true
    var date: Date
    var open: (Date) -> Void

    var body: some View {
        let cal = Calendar.current
        let earlier: [(String, Date)] = [("A month ago", -1), ("Six months ago", -6)].compactMap { label, months in
            cal.date(byAdding: .month, value: months, to: date).map { (label, $0) }
        } + (1...5).compactMap { years in
            cal.date(byAdding: .year, value: -years, to: date).map { (years == 1 ? "A year ago" : "\(years) years ago", $0) }
        }
        let found = earlier.filter { store.log($0.1).hasJournal }
        if isOn, !found.isEmpty {
            Panel("On this day") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(found, id: \.0) { label, day in
                        let entry = store.log(day)
                        Button { open(day) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(label) · \(day.formatted(.dateTime.day().month(.abbreviated).year()))")
                                    .font(.callout.weight(.medium))
                                Text(entry.note.isEmpty ? entry.gratitude : entry.note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// Find days by the words in them.
struct JournalSearchPanel: View {
    @EnvironmentObject var store: AppStore
    @State private var query = ""
    var open: (Date) -> Void

    private var results: [(Date, DayLog)] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        return store.data.days.compactMap { key, log -> (Date, DayLog)? in
            guard let date = Day.date(fromKey: key),
                  log.note.localizedCaseInsensitiveContains(q) || log.gratitude.localizedCaseInsensitiveContains(q) else { return nil }
            return (date, log)
        }
        .sorted { $0.0 > $1.0 }
    }

    var body: some View {
        Panel("Search the journal") {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Words to find", text: $query)
                    .textFieldStyle(.roundedBorder)
                let found = results
                if query.trimmingCharacters(in: .whitespaces).count >= 2 {
                    if found.isEmpty {
                        Text("No days mention that.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(found.count) day\(found.count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(found.prefix(20), id: \.0) { day, log in
                            Button { open(day) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()))
                                        .font(.callout.weight(.medium))
                                    Text(snippet(log.note.localizedCaseInsensitiveContains(query) ? log.note : log.gratitude))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    /// The words around the first match.
    private func snippet(_ text: String) -> String {
        guard let range = text.range(of: query, options: .caseInsensitive) else { return text }
        let start = text.index(range.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
        return (start > text.startIndex ? "…" : "") + String(text[start...])
    }
}

/// Settings, General, "Journal".
struct JournalMoreSettings: View {
    @AppStorage(JournalMore.promptsKey) private var prompts = true
    @AppStorage(JournalMore.onThisDayKey) private var onThisDay = true

    var body: some View {
        Toggle("A writing prompt in the empty Notes box, a new one each day", isOn: $prompts)
        Toggle("On this day: what you wrote a month, six months and a year ago", isOn: $onThisDay)
    }
}

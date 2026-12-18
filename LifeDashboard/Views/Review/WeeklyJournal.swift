import SwiftUI
import AppKit

/// Weekly review to the Journal: "Save to Journal" on the Review screen's "Your week" card adds the
/// week's summary (focus, habits, tasks, desk time, the highlights and, if you like, your mood) to the
/// Journal note of the week's last day (Sunday, or today while the week is still going).
/// Saving again replaces the same block instead of adding a second copy, and "Take it out" removes
/// exactly what was added. It can also save by itself when the week is wrapped up (off by default).
/// The Journal lives in AppStore.shared, so the note syncs like anything else written there; nothing
/// new goes online. Which weeks were saved, and the switches, are Mac-only (UserDefaults weeklyJournal.*).
@MainActor
final class WeeklyJournal: ObservableObject {
    static let shared = WeeklyJournal()

    private enum K {
        static let auto = "weeklyJournal.auto"
        static let mood = "weeklyJournal.mood"
        static let saved = "weeklyJournal.saved"
        static let autoWeek = "weeklyJournal.autoWeek"
        static let last = "weeklyJournal.last"
    }

    /// What was put in the Journal for one week, so it can be updated or taken out again.
    struct Entry: Codable, Equatable {
        /// The Journal day it went into ("yyyy-MM-dd").
        var day: String
        /// The exact text added.
        var text: String
        var at: Date
    }

    /// Where a week stands, for the row on the card.
    enum Status {
        case notSaved
        /// In the Journal, and the same as the numbers now.
        case saved(Entry)
        /// In the Journal, but the week has moved on since (more focus, a habit ticked).
        case outdated(Entry)
        /// Saved once, but the text was changed or deleted in the Journal since.
        case edited(Entry)
    }

    /// Save the week to the Journal by itself when the weekly review time comes.
    @Published var autoSave: Bool { didSet { defaults.set(autoSave, forKey: K.auto) } }
    /// Add a "Mood" line from the moods logged in the Journal that week.
    @Published var includeMood: Bool { didSet { defaults.set(includeMood, forKey: K.mood) } }
    /// Week key (its Monday) → what was saved.
    @Published private(set) var saved: [String: Entry] = [:]
    /// What happened last time it saved by itself, for the row's footer.
    @Published private(set) var last: String?

    private let defaults = UserDefaults.standard

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [K.auto: false, K.mood: true])
        autoSave = d.bool(forKey: K.auto)
        includeMood = d.bool(forKey: K.mood)
        last = d.string(forKey: K.last)
        if let data = d.data(forKey: K.saved),
           let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            saved = decoded
        }
    }

    private func keep(_ entries: [String: Entry]) {
        // Keeps about a year of weeks.
        var kept = entries
        if kept.count > 60 {
            for key in kept.keys.sorted().prefix(kept.count - 60) { kept.removeValue(forKey: key) }
        }
        saved = kept
        if let data = try? JSONEncoder().encode(kept) { defaults.set(data, forKey: K.saved) }
    }

    // MARK: Which day, what text

    /// The Journal day a week goes into: its Sunday, or today while the week is still going.
    func day(for week: WeekSummary) -> Date {
        let sunday = Day.adding(6, to: week.start)
        let today = Day.start()
        return sunday > today ? today : sunday
    }

    /// "today's Journal", "Sunday 22 Nov's Journal".
    func dayPhrase(_ day: Date) -> String {
        Day.isSameDay(day, Date()) ? "today's Journal"
            : day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)) + "'s Journal"
    }

    /// "Mostly Good (5 days logged)", from the moods in the Journal that week. Nil when none.
    func moodLine(_ week: WeekSummary) -> String? {
        let moods = week.days.prefix(week.counted).compactMap { AppStore.shared.log($0).mood }
        guard !moods.isEmpty else { return nil }
        let average = Double(moods.reduce(0, +)) / Double(moods.count)
        let word = Mood.name(Int(average.rounded()))
        return "Mood: mostly \(word) (\(moods.count) \(moods.count == 1 ? "day" : "days") logged)"
    }

    /// The block that goes into the Journal: the same text as "Copy as text", with a mood line
    /// before the highlights.
    func block(_ week: WeekSummary) -> String {
        var lines = WeeklyReview.shared.text(week).components(separatedBy: "\n")
        lines[0] = "Weekly review: " + lines[0].replacingOccurrences(of: "Week of ", with: "")
        if includeMood, let mood = moodLine(week) {
            let at = lines.firstIndex { $0.hasPrefix("• ") } ?? lines.count
            lines.insert(mood, at: at)
        }
        return lines.joined(separator: "\n")
    }

    func status(_ week: WeekSummary) -> Status {
        guard let entry = saved[Day.key(week.start)] else { return .notSaved }
        let note = Day.date(fromKey: entry.day).map { AppStore.shared.log($0).note } ?? ""
        guard note.contains(entry.text) else { return .edited(entry) }
        return entry.text == block(week) ? .saved(entry) : .outdated(entry)
    }

    // MARK: Saving

    /// Adds the week to the Journal, or replaces the copy saved before if it's still there untouched.
    @discardableResult
    func save(_ week: WeekSummary) -> Date {
        let weekKey = Day.key(week.start)
        let text = block(week)
        let store = AppStore.shared
        var target = self.day(for: week)

        if let old = saved[weekKey], let oldDay = Day.date(fromKey: old.day),
           store.log(oldDay).note.contains(old.text) {
            // Update in place, on the day it went to first.
            target = oldDay
            store.updateLog(oldDay) { log in
                if let range = log.note.range(of: old.text, options: .backwards) {
                    log.note.replaceSubrange(range, with: text)
                }
            }
        } else {
            store.updateLog(target) { log in
                log.note = log.note.isEmpty ? text : log.note + "\n\n" + text
            }
        }
        var entries = saved
        entries[weekKey] = Entry(day: Day.key(target), text: text, at: Date())
        keep(entries)
        return target
    }

    /// Takes the saved block back out of the Journal (only the exact text that was added).
    func remove(_ week: WeekSummary) {
        let weekKey = Day.key(week.start)
        guard let entry = saved[weekKey] else { return }
        if let day = Day.date(fromKey: entry.day) {
            AppStore.shared.updateLog(day) { log in
                for piece in ["\n\n" + entry.text, entry.text + "\n\n", entry.text] {
                    if let range = log.note.range(of: piece, options: .backwards) {
                        log.note.removeSubrange(range)
                        break
                    }
                }
            }
        }
        var entries = saved
        entries.removeValue(forKey: weekKey)
        keep(entries)
    }

    /// Opens the Journal on the day the week went into.
    func open(_ day: Date) {
        JournalJump.pending = day
        Router.shared.pane = .journal
        TapIn.openMainWindow()
    }

    /// Called every minute by WeeklyReview.check: when the review time comes (same day only),
    /// saves the week once, if "save by itself" is on.
    func autoCheck(now: Date = Date()) {
        let review = WeeklyReview.shared
        guard autoSave, review.isOn, let time = review.reviewTime(inWeekOf: now), now >= time,
              Day.isSameDay(now, time) else { return }
        let key = Day.key(WeeklyReview.weekStart(now))
        guard defaults.string(forKey: K.autoWeek) != key else { return }
        defaults.set(key, forKey: K.autoWeek)
        let week = review.summary(weekOf: now)
        let day = save(week)
        let text = "Saved the week of \(WeeklyReview.rangeText(week.start)) to \(dayPhrase(day)) by itself at \(now.formatted(date: .omitted, time: .shortened))."
        last = text
        defaults.set(text, forKey: K.last)
    }
}

/// Lets another screen open the Journal on a particular day: JournalView picks it up when it appears.
@MainActor
enum JournalJump {
    static var pending: Date?

    static func take() -> Date? {
        defer { pending = nil }
        return pending
    }
}

// MARK: - The row on the "Your week" card

/// "Save to Journal" under the week's numbers: what's in the Journal for this week, and the buttons.
struct WeeklyJournalRow: View {
    var week: WeekSummary
    @ObservedObject private var journal = WeeklyJournal.shared
    @ObservedObject private var review = WeeklyReview.shared
    /// Redraws when the Journal changes (an edit there changes the status).
    @ObservedObject private var store = AppStore.shared
    @State private var justSaved = false

    var body: some View {
        let status = journal.status(week)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: icon(status))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(color(status))
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(status))
                        .font(.callout.weight(.medium))
                    Text(detail(status))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                buttons(status)
            }
            HStack(spacing: 16) {
                Toggle("Save it by itself when the week is wrapped up", isOn: $journal.autoSave)
                    .help("At the weekly review time (\(Calendar.current.weekdaySymbols[review.weekday - 1]) \(review.reviewTimeOfDay.formatted(date: .omitted, time: .shortened))), the week goes into the Journal without asking")
                Toggle("Include my mood", isOn: $journal.includeMood)
                    .help("Adds a line with your usual mood that week, from the moods logged in the Journal")
                Spacer(minLength: 0)
            }
            .font(.callout)
            if journal.autoSave, let last = journal.last {
                Text(last)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    // MARK: Words

    private func icon(_ status: WeeklyJournal.Status) -> String {
        switch status {
        case .notSaved: return "book.closed"
        case .saved: return "book.closed.fill"
        case .outdated: return "arrow.triangle.2.circlepath"
        case .edited: return "pencil.line"
        }
    }

    private func color(_ status: WeeklyJournal.Status) -> Color {
        switch status {
        case .saved: return Theme.good
        case .outdated: return Theme.accent
        default: return .secondary
        }
    }

    private func title(_ status: WeeklyJournal.Status) -> String {
        switch status {
        case .notSaved: return "Keep this week in your Journal"
        case .saved: return justSaved ? "Saved to the Journal" : "In your Journal"
        case .outdated: return "In your Journal, but the week has moved on"
        case .edited: return "Saved before, then changed in the Journal"
        }
    }

    private func detail(_ status: WeeklyJournal.Status) -> String {
        switch status {
        case .notSaved:
            let more = journal.includeMood ? ", your mood" : ""
            return "Adds the numbers\(more) and highlights to \(journal.dayPhrase(journal.day(for: week))), under anything already written there."
        case .saved(let entry):
            return "On \(phrase(entry)), saved \(when(entry.at)). Saving again replaces it rather than adding a copy."
        case .outdated(let entry):
            return "On \(phrase(entry)), saved \(when(entry.at)). Update it to the numbers now."
        case .edited(let entry):
            return "The copy on \(phrase(entry)) was edited or deleted there, so it's left alone. Saving adds a fresh copy."
        }
    }

    private func phrase(_ entry: WeeklyJournal.Entry) -> String {
        guard let day = Day.date(fromKey: entry.day) else { return "the Journal" }
        return journal.dayPhrase(day)
    }

    private func when(_ date: Date) -> String {
        Day.isSameDay(date, Date()) ? "today at \(date.formatted(date: .omitted, time: .shortened))"
            : date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute())
    }

    // MARK: Buttons

    @ViewBuilder
    private func buttons(_ status: WeeklyJournal.Status) -> some View {
        HStack(spacing: 8) {
            switch status {
            case .notSaved, .edited:
                Button {
                    save()
                } label: {
                    Label("Save to Journal", systemImage: "square.and.arrow.down")
                }
                .help("Add this week's summary to the Journal")
            case .outdated(let entry):
                Button {
                    save()
                } label: {
                    Label("Update", systemImage: "arrow.triangle.2.circlepath")
                }
                .help("Replace the saved summary with this week's numbers now")
                openButton(entry)
                removeButton
            case .saved(let entry):
                openButton(entry)
                removeButton
            }
        }
    }

    private func openButton(_ entry: WeeklyJournal.Entry) -> some View {
        Button {
            if let day = Day.date(fromKey: entry.day) { journal.open(day) }
        } label: {
            Label("Open Journal", systemImage: "book")
        }
        .help("Open the Journal on that day")
    }

    private var removeButton: some View {
        Button("Take it out") {
            journal.remove(week)
            justSaved = false
        }
        .buttonStyle(.borderless)
        .help("Remove exactly what was added from the Journal; anything else you wrote stays")
    }

    private func save() {
        journal.save(week)
        NSSound(named: "Pop")?.play()
        justSaved = true
    }
}

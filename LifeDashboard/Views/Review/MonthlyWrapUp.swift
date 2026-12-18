import SwiftUI
import AppKit
import UserNotifications

/// The notification category for the monthly review, so the app's notification delegate
/// (HabitNudgeNotifications in HabitNudge.swift) can tell it apart and open Review on a click.
let monthlyReviewCategory = "monthly.review"

/// Monthly review on the 1st: the month's version of the weekly review's notification and
/// "Save to Journal". On the 1st of each month (9:00 am unless changed) a Mac notification says last
/// month is ready, with its focus, habits, tasks and mood; clicking it opens the Review screen, where
/// the "Your month" card opens on last month. "Save to Journal" on the card adds the month's summary
/// (the "Copy as text" numbers and highlights) to the Journal note of the month's last day (or today
/// while the month is still going); saving again replaces the same block, and "Take it out" removes
/// exactly what was added. It can also save by itself on the 1st (off by default).
/// It reads MonthlyReview's numbers; the Journal lives in AppStore.shared, so the note syncs like
/// anything else written there. Nothing new goes online; Tap In is only read.
/// Mac-only settings in UserDefaults (monthlyWrapUp.*).
@MainActor
final class MonthlyWrapUp: ObservableObject {
    static let shared = MonthlyWrapUp()

    private enum K {
        static let notify = "monthlyWrapUp.notify"
        static let minutes = "monthlyWrapUp.minutes"
        static let sound = "monthlyWrapUp.sound"
        static let sentMonth = "monthlyWrapUp.sentMonth"
        static let last = "monthlyWrapUp.last"
        static let auto = "monthlyWrapUp.auto"
        static let mood = "monthlyWrapUp.mood"
        static let saved = "monthlyWrapUp.saved"
        static let autoMonth = "monthlyWrapUp.autoMonth"
        static let journalLast = "monthlyWrapUp.journalLast"
    }

    /// A Mac notification on the 1st when last month is ready.
    @Published var notify: Bool { didSet { defaults.set(notify, forKey: K.notify); if notify { askPermission() } } }
    /// When it comes on the 1st, in minutes after midnight (9:00 = 540).
    @Published var minutes: Int { didSet { defaults.set(minutes, forKey: K.minutes) } }
    @Published var sound: Bool { didSet { defaults.set(sound, forKey: K.sound) } }
    /// Save last month to the Journal by itself on the 1st.
    @Published var autoSave: Bool { didSet { defaults.set(autoSave, forKey: K.auto) } }
    /// Keep the "Mood" line in the Journal copy.
    @Published var includeMood: Bool { didSet { defaults.set(includeMood, forKey: K.mood) } }
    /// Month key (its 1st) → what was put in the Journal.
    @Published private(set) var saved: [String: WeeklyJournal.Entry] = [:]
    /// What the notification did last, for the card's footer.
    @Published private(set) var last: String?
    /// What happened last time it saved to the Journal by itself.
    @Published private(set) var journalLast: String?

    private let defaults = UserDefaults.standard
    private var timer: Timer?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [K.notify: true, K.minutes: 9 * 60, K.sound: true, K.auto: false, K.mood: true])
        notify = d.bool(forKey: K.notify)
        minutes = max(0, min(24 * 60 - 1, d.integer(forKey: K.minutes)))
        sound = d.bool(forKey: K.sound)
        autoSave = d.bool(forKey: K.auto)
        includeMood = d.bool(forKey: K.mood)
        last = d.string(forKey: K.last)
        journalLast = d.string(forKey: K.journalLast)
        if let data = d.data(forKey: K.saved),
           let decoded = try? JSONDecoder().decode([String: WeeklyJournal.Entry].self, from: data) {
            saved = decoded
        }

        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in MonthlyWrapUp.shared.check() }
        }
        // Catches up straight after the Mac wakes, if the time passed while it slept (same day only).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(30))
                MonthlyWrapUp.shared.check()
            }
        }
    }

    private func askPermission() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    // MARK: When

    /// The notification time on the 1st of the month that holds `date`.
    func reviewTime(inMonthOf date: Date = Date()) -> Date? {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: MonthlyReview.monthStart(date))
    }

    var reviewTimeOfDay: Date {
        get { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            minutes = (parts.hour ?? 9) * 60 + (parts.minute ?? 0)
        }
    }

    /// The 1st, at or after the notification time: last month is "wrapped up" today.
    private func isDue(_ now: Date) -> Bool {
        guard let time = reviewTime(inMonthOf: now) else { return false }
        return now >= time && Day.isSameDay(now, time)
    }

    /// Runs every minute: on the 1st, once its time has come, saves last month to the Journal (if
    /// that's switched on) and sends the notification. Only on the 1st itself: if the Mac was off all
    /// day, it waits for next month.
    func check(now: Date = Date()) {
        guard MonthlyReview.shared.isOn, isDue(now) else { return }
        let key = Day.key(MonthlyReview.monthStart(now))
        if autoSave, defaults.string(forKey: K.autoMonth) != key {
            defaults.set(key, forKey: K.autoMonth)
            let month = MonthlyReview.shared.summary(monthsBack: 1)
            if month.hasAnything {
                let day = save(month)
                let text = "Saved \(MonthlyReview.name(month.start)) to \(WeeklyJournal.shared.dayPhrase(day)) by itself on the 1st at \(now.formatted(date: .omitted, time: .shortened))."
                journalLast = text
                defaults.set(text, forKey: K.journalLast)
            }
        }
        if notify, defaults.string(forKey: K.sentMonth) != key {
            defaults.set(key, forKey: K.sentMonth)
            post(MonthlyReview.shared.summary(monthsBack: 1), trial: false)
        }
    }

    // MARK: The notification

    /// Shows the notification now, with the month the card opens on (this month so far, or last month on the 1st).
    func tryIt() {
        post(MonthlyReview.shared.summary(monthsBack: MonthlyReview.shared.defaultMonthsBack), trial: true)
    }

    private func post(_ s: MonthSummary, trial: Bool) {
        let review = MonthlyReview.shared
        let before = review.previous(s)
        let content = UNMutableNotificationContent()
        content.title = "Your month: \(MonthlyReview.name(s.start))\(s.isCurrent && s.counted < s.days.count ? " so far" : "")"
        var body = "Focus \(FocusGoal.text(s.focus))"
        if before.hasAnything,
           let change = MonthlyReview.change(Double(s.focus), Double(before.focus), describe: { FocusGoal.text(Int($0)) }, steady: 30),
           change.up != nil {
            body += " (\(change.text))"
        }
        if let rate = s.habitRate { body += ". Habits \(Int((rate * 100).rounded()))%" }
        body += ". \(s.tasks) \(s.tasks == 1 ? "task" : "tasks") done"
        if let mood = s.moodAverage { body += ". Mood mostly \(Mood.name(Int(mood.rounded())))" }
        body += ". Click to see the month."
        content.body = body
        content.categoryIdentifier = monthlyReviewCategory
        if sound { content.sound = .default }
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
                await MainActor.run { MonthlyWrapUp.shared.note("Couldn't show the notification: notifications for Life Dashboard are turned off in System Settings, Notifications.") }
                return
            }
            try? await center.add(UNNotificationRequest(identifier: "monthly.review", content: content, trigger: nil))
        }
        let when = Date().formatted(date: .omitted, time: .shortened)
        note(trial ? "Showed a test notification at \(when)."
                   : "Told you about \(MonthlyReview.name(s.start)) at \(when) on the 1st.")
    }

    fileprivate func note(_ text: String) {
        last = text
        defaults.set(text, forKey: K.last)
    }

    /// Clicking the notification: opens the Review screen (the "Your month" card opens on last month on the 1st).
    func open() {
        Router.shared.pane = .review
        TapIn.openMainWindow()
    }

    /// One line for the footer: when the next notification comes.
    func nextDescription(now: Date = Date()) -> String {
        guard notify else { return "No notification: the card is here whenever you look" }
        let time = reviewTimeOfDay.formatted(date: .omitted, time: .shortened)
        if isDue(now), defaults.string(forKey: K.sentMonth) != Day.key(MonthlyReview.monthStart(now)) {
            return "Any moment now"
        }
        if let due = reviewTime(inMonthOf: now), now < due { return "Next: today at \(time)" }
        let next = Calendar.current.date(byAdding: .month, value: 1, to: MonthlyReview.monthStart(now)) ?? now
        return "Next: \(next.formatted(.dateTime.day().month(.wide))) at \(time)"
    }

    // MARK: Journal

    private func keep(_ entries: [String: WeeklyJournal.Entry]) {
        // Keeps a few years of months.
        var kept = entries
        if kept.count > 48 {
            for key in kept.keys.sorted().prefix(kept.count - 48) { kept.removeValue(forKey: key) }
        }
        saved = kept
        if let data = try? JSONEncoder().encode(kept) { defaults.set(data, forKey: K.saved) }
    }

    /// The Journal day a month goes into: its last day, or today while the month is still going.
    func day(for month: MonthSummary) -> Date {
        let lastDay = Day.adding(month.days.count - 1, to: month.start)
        let today = Day.start()
        return lastDay > today ? today : lastDay
    }

    /// The block that goes into the Journal: the same text as "Copy as text", headed "Monthly review".
    func block(_ month: MonthSummary) -> String {
        var lines = MonthlyReview.shared.text(month).components(separatedBy: "\n")
        lines[0] = "Monthly review: " + lines[0]
        if !includeMood { lines.removeAll { $0.hasPrefix("• Mood: ") } }
        return lines.joined(separator: "\n")
    }

    func status(_ month: MonthSummary) -> WeeklyJournal.Status {
        guard let entry = saved[Day.key(month.start)] else { return .notSaved }
        let note = Day.date(fromKey: entry.day).map { AppStore.shared.log($0).note } ?? ""
        guard note.contains(entry.text) else { return .edited(entry) }
        return entry.text == block(month) ? .saved(entry) : .outdated(entry)
    }

    /// Adds the month to the Journal, or replaces the copy saved before if it's still there untouched.
    @discardableResult
    func save(_ month: MonthSummary) -> Date {
        let monthKey = Day.key(month.start)
        let text = block(month)
        let store = AppStore.shared
        var target = day(for: month)

        if let old = saved[monthKey], let oldDay = Day.date(fromKey: old.day),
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
        entries[monthKey] = WeeklyJournal.Entry(day: Day.key(target), text: text, at: Date())
        keep(entries)
        return target
    }

    /// Takes the saved block back out of the Journal (only the exact text that was added).
    func remove(_ month: MonthSummary) {
        let monthKey = Day.key(month.start)
        guard let entry = saved[monthKey] else { return }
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
        entries.removeValue(forKey: monthKey)
        keep(entries)
    }
}

// MARK: - "Save to Journal" on the "Your month" card

/// The month's "Save to Journal" row: what's in the Journal for this month, and the buttons.
struct MonthlyJournalRow: View {
    var month: MonthSummary
    @ObservedObject private var wrap = MonthlyWrapUp.shared
    /// Redraws when the Journal changes (an edit there changes the status).
    @ObservedObject private var store = AppStore.shared
    @State private var justSaved = false

    var body: some View {
        let status = wrap.status(month)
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
                Toggle("Save last month by itself on the 1st", isOn: $wrap.autoSave)
                    .help("On the 1st at \(wrap.reviewTimeOfDay.formatted(date: .omitted, time: .shortened)), last month goes into the Journal without asking")
                Toggle("Include my mood", isOn: $wrap.includeMood)
                    .help("Keeps the line with your usual mood that month, from the moods logged in the Journal")
                Spacer(minLength: 0)
            }
            .font(.callout)
            if wrap.autoSave, let last = wrap.journalLast {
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
        case .notSaved: return "Keep this month in your Journal"
        case .saved: return justSaved ? "Saved to the Journal" : "In your Journal"
        case .outdated: return "In your Journal, but the month has moved on"
        case .edited: return "Saved before, then changed in the Journal"
        }
    }

    private func detail(_ status: WeeklyJournal.Status) -> String {
        switch status {
        case .notSaved:
            return "Adds \(MonthlyReview.name(month.start))'s numbers and highlights to \(WeeklyJournal.shared.dayPhrase(wrap.day(for: month))), under anything already written there."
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
        return WeeklyJournal.shared.dayPhrase(day)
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
                .disabled(!month.hasAnything)
                .help(month.hasAnything ? "Add this month's summary to the Journal" : "Nothing was recorded this month")
            case .outdated(let entry):
                Button {
                    save()
                } label: {
                    Label("Update", systemImage: "arrow.triangle.2.circlepath")
                }
                .help("Replace the saved summary with this month's numbers now")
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
            if let day = Day.date(fromKey: entry.day) { WeeklyJournal.shared.open(day) }
        } label: {
            Label("Open Journal", systemImage: "book")
        }
        .help("Open the Journal on that day")
    }

    private var removeButton: some View {
        Button("Take it out") {
            wrap.remove(month)
            justSaved = false
        }
        .buttonStyle(.borderless)
        .help("Remove exactly what was added from the Journal; anything else you wrote stays")
    }

    private func save() {
        wrap.save(month)
        NSSound(named: "Pop")?.play()
        justSaved = true
    }
}

// MARK: - The notification's settings on the "Your month" card

/// "Tell me on the 1st at 9:00 am", Sound and Try it, with a footer saying when it comes next.
struct MonthlyWrapUpSettings: View {
    @ObservedObject private var wrap = MonthlyWrapUp.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Toggle("Tell me when last month is ready, on the 1st at", isOn: $wrap.notify)
                DatePicker("Time", selection: Binding(get: { wrap.reviewTimeOfDay }, set: { wrap.reviewTimeOfDay = $0 }),
                           displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!wrap.notify)
                Toggle("Sound", isOn: $wrap.sound)
                    .disabled(!wrap.notify)
                Spacer(minLength: 8)
                Button {
                    wrap.tryIt()
                } label: {
                    Label("Try it", systemImage: "bell")
                }
                .help("Show the notification now, with the month shown first on this card")
            }
            .font(.callout)
            Text(footer)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: String {
        let next = wrap.nextDescription()
        if let last = wrap.last { return "\(next). \(last)" }
        return "\(next). Clicking it opens this card on last month."
    }
}

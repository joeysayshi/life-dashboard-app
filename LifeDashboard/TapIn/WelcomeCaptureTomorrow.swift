import SwiftUI

// MARK: - "For tomorrow: …" under the welcome screen's quick capture

/// A small line under the welcome screen's Quick capture box that lists what you've put on
/// tomorrow's list from there ("For tomorrow: Buy milk, Call mum"), like the "For tomorrow: …"
/// line under the add box on the iPhone's Mac screen web page. Tasks due tomorrow don't show in
/// "Due today", so this makes it clear they went on tomorrow's list and didn't vanish.
///
/// It's worked out from the tasks saved while this welcome is up (the box's Undo list), read
/// fresh from AppStore.shared each time, so a task that's undone, ticked off or moved to another
/// day drops off on its own. It counts a task whichever way it got tomorrow: the Today / Tomorrow
/// button (TapIn/WelcomeCaptureDay.swift) or "… tomorrow" typed at the end. With the second
/// switch on it also says how many were already on tomorrow's list ("· 3 already there").
///
/// Switches: Tap In screen, "Customise the welcome screen", Quick capture:
/// "Show “For tomorrow: …” under the box" (UserDefaults welcome.captureTomorrow, on) and
/// "Count what was already on tomorrow's list" (welcome.captureTomorrow.others, on).
/// Only reads Tasks on this Mac; nothing is stored, changed or sent anywhere.
enum WelcomeCaptureTomorrow {
    static let key = "welcome.captureTomorrow"
    static let othersKey = "welcome.captureTomorrow.others"

    /// What the line shows: the titles added from the box, and how many others were already due.
    struct Summary: Equatable {
        var added: [String]
        var others: Int
    }

    /// Tasks added from the box (by id, oldest first) that are still open and due tomorrow, plus
    /// how many other open tasks are due tomorrow. Nil when nothing from the box is for tomorrow.
    static func summary(addedIDs: [UUID], tasks: [TaskItem], today: Date, countOthers: Bool) -> Summary? {
        let tomorrow = Day.adding(1, to: Day.start(today))
        func isForTomorrow(_ task: TaskItem) -> Bool {
            guard let due = task.due, !task.isDone else { return false }
            return Day.isSameDay(due, tomorrow)
        }
        var seen = Set<UUID>()
        var added: [String] = []
        for id in addedIDs where !seen.contains(id) {
            seen.insert(id)
            if let task = tasks.first(where: { $0.id == id }), isForTomorrow(task) {
                added.append(task.title)
            }
        }
        guard !added.isEmpty else { return nil }
        let others = countOthers ? tasks.filter { !seen.contains($0.id) && isForTomorrow($0) }.count : 0
        return Summary(added: added, others: others)
    }

    /// "Buy milk, Call mum and Pay rent", or the first few and "and 2 more".
    static func names(_ titles: [String], shown: Int = 4) -> String {
        guard titles.count > 1 else { return titles.first ?? "" }
        if titles.count > shown {
            return titles.prefix(shown).joined(separator: ", ") + " and \(titles.count - shown) more"
        }
        return titles.dropLast().joined(separator: ", ") + " and " + (titles.last ?? "")
    }
}

/// The line itself: a sunrise, "For tomorrow:", the names, and the count of the rest.
struct WelcomeCaptureTomorrowLine: View {
    @EnvironmentObject var store: AppStore
    /// Tasks saved from the box while the welcome is up, oldest first.
    let addedIDs: [UUID]
    /// The welcome's "today", fixed when it opened.
    let today: Date

    @AppStorage(WelcomeCaptureTomorrow.key) private var isOn = true
    @AppStorage(WelcomeCaptureTomorrow.othersKey) private var countOthers = true

    private var summary: WelcomeCaptureTomorrow.Summary? {
        guard isOn else { return nil }
        return WelcomeCaptureTomorrow.summary(addedIDs: addedIDs, tasks: store.data.tasks,
                                              today: today, countOthers: countOthers)
    }

    var body: some View {
        if let summary {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: WelcomeCaptureDay.tomorrow.symbol)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 18)
                (Text("For tomorrow: ").foregroundStyle(.secondary)
                 + Text(WelcomeCaptureTomorrow.names(summary.added)).fontWeight(.medium)
                 + Text(summary.others > 0 ? "  ·  \(summary.others) already there" : "")
                    .foregroundStyle(.secondary))
                    .font(.callout)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .help(summary.others > 0
                  ? "What you've put on tomorrow's list from here, and how many other tasks are already due tomorrow. They're in Tasks, due tomorrow."
                  : "What you've put on tomorrow's list from here. They're in Tasks, due tomorrow.")
            .accessibilityElement(children: .combine)
            .transition(.opacity)
        }
    }
}

/// The two switches, shown inside the Quick capture group of "Customise the welcome screen"
/// (WelcomeCaptureTonightSettings), under the Today / Tomorrow button's.
struct WelcomeCaptureTomorrowSettings: View {
    @AppStorage(WelcomeCaptureTomorrow.key) private var isOn = true
    @AppStorage(WelcomeCaptureTomorrow.othersKey) private var countOthers = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                Label("Show \u{201C}For tomorrow: \u{2026}\u{201D} under the box", systemImage: "sunrise")
            }
            .help("After you add tasks for tomorrow from the capture box (with the Tomorrow button or by ending with \u{201C}tomorrow\u{201D}), a small line under the box lists them, so it's clear they went on tomorrow's list.")
            if isOn {
                Toggle("Count what was already on tomorrow's list", isOn: $countOthers)
                    .padding(.leading, 22)
                    .help("Adds \u{201C}· 3 already there\u{201D} for the other tasks that were already due tomorrow.")
            }
        }
    }
}

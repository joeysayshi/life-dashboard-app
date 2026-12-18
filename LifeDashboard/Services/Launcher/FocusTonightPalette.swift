import SwiftUI

/// "What ends tonight?" in the ⌘K box (23 Nov): type "tonight", "ends tonight", "what ends tonight?"
/// or "save my run" on a Sunday and the area goal runs of weeks in a row that would end at midnight
/// show as rows, longest run first: "Save your Mind run: focus 40 min", with how many weeks it is and
/// how much is left. Return starts a block on that area just long enough to reach the goal (what's
/// left rounded up to 5 min, 15 min to 2 h, the same as the welcome screen's ▶). ⌘K on a row starts
/// it for your usual length instead, or opens the Focus screen.
/// Which runs count comes straight from the Sunday reminder's own check
/// (FocusAreaGoalReminder.atRisk(minRun: 1): reached last week, not yet this week, the running block
/// included), so ⌘K, Joey, the Focus screen, the welcome screen and the menu bar target always agree.
/// A run that can't be reached before midnight any more gets a row saying so (Return opens the Focus
/// screen). While a block runs, the rows say whether it already counts and Return opens the Focus
/// screen instead of starting a second block. On other days, or when every run is safe, one quiet row
/// says nothing ends tonight (and which runs are heading into Sunday).
/// The rows go first, above "Ask Joey", because "what ends tonight?" reads like a question.
///
/// Switch: Settings, Search, "Focus from the search box": "Runs that end tonight when you type
/// “tonight”" (UserDefaults launcher.focusTonight, on). Needs area goals (Focus screen, "Area goals").
/// Read only; nothing new is saved or sent.
@MainActor
enum FocusTonightPalette {
    static let key = "launcher.focusTonight"

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    // MARK: Reading what was typed

    /// The words that ask for it. "tonight" anywhere, or a few ways of saying "save my run".
    static func matches(_ query: String) -> Bool {
        var text = query.trimmingCharacters(in: .whitespaces).lowercased()
        while text.hasSuffix("?") { text.removeLast() }
        text = text.replacingOccurrences(of: "\u{2019}", with: "'")
        guard text.count >= 4 else { return false }
        if text.contains("tonight") { return true }
        // A few letters of "tonight" on their own: "toni", "tonig".
        if text.count >= 4, "tonight".hasPrefix(text) { return true }
        let phrases = ["save my run", "save a run", "save run", "save my runs", "runs at risk",
                       "run at risk", "runs ending", "what ends", "ends at midnight", "area goal runs"]
        return phrases.contains { text.hasPrefix($0) || $0.hasPrefix(text) && text.count >= 6 }
    }

    // MARK: Rows for the search box

    static func rows(_ query: String, now: Date = Date()) -> [PaletteCommand] {
        guard isOn, matches(query), FocusAreaGoals.shared.isOn, WeeklyAreaGoals.hasGoals else { return [] }
        let risky = FocusAreaGoalReminder.shared.atRisk(minRun: 1)

        // Runs only end at midnight on Sunday (weeks run Monday to Sunday).
        guard Day.weekday(now) == 1 else { return [quietRow(risky: risky, sunday: false)] }
        guard !risky.isEmpty else { return [quietRow(risky: [], sunday: true)] }

        let midnight = Calendar.current.startOfDay(for: Day.adding(1, to: now))
        let minutesLeft = max(0, Int(midnight.timeIntervalSince(now) / 60))
        return risky.map { row($0, minutesLeft: minutesLeft) }
    }

    /// One run at risk.
    private static func row(_ item: FocusAreaGoalReminder.AtRisk, minutesLeft: Int) -> PaletteCommand {
        let timer = FocusTimer.shared
        let area = item.area
        let block = WelcomeAreaGoalRuns.blockMinutes(item.left)
        let usual = max(1, AppStore.shared.data.settings.focusMinutes)
        let run = FocusAreaGoalRuns.weeksText(item.run, atLimit: item.atLimit)
        let left = FocusAreaGoals.text(item.left)
        let untilMidnight = FocusAreaGoals.text(minutesLeft)
        let id = "focus.tonight.\(area.rawValue)"
        let openFocus = PaletteAction(title: "Open the Focus screen", symbol: "timer") {
            Router.shared.pane = .focus
        }

        // Too late: more left than there is time before midnight.
        if item.left > minutesLeft {
            return PaletteCommand(id: id,
                                  title: "Your \(area.title) run can't be saved tonight",
                                  subtitle: "\(run) in a row  ·  \(left) still to go, only \(untilMidnight) until midnight  ·  it starts again next week",
                                  symbol: area.symbol, group: "Ends tonight",
                                  keywords: "tonight ends run save area goal \(area.title)",
                                  accessory: "Too late", verb: "Open Focus",
                                  actions: [], remember: false) {
                Router.shared.pane = .focus
            }
        }

        // A block is running: don't start a second one.
        if timer.isActive {
            let counts = timer.area == area
            let title = counts
                ? "Your running block is saving the \(area.title) run"
                : "Save your \(area.title) run after this block"
            let subtitle = counts
                ? "\(run) in a row  ·  \(left) still to go  ·  \(timer.timeText) left on this block"
                : "\(run) in a row  ·  \(left) still to go before midnight  ·  about \(FocusQuickStart.lengthText(block)) on \(area.title) saves it"
            return PaletteCommand(id: id, title: title, subtitle: subtitle,
                                  symbol: area.symbol, group: "Ends tonight",
                                  keywords: "tonight ends run save area goal \(area.title)",
                                  accessory: "Ends tonight", verb: "Open Focus",
                                  actions: [], remember: false) {
                Router.shared.pane = .focus
            }
        }

        var actions: [PaletteAction] = []
        if usual != block {
            actions.append(PaletteAction(title: "Start for \(FocusQuickStart.lengthText(usual)) instead (your usual length)", symbol: "timer") {
                FocusQuickStart.start(label: "", minutes: usual, area: area)
            })
        }
        actions.append(openFocus)

        return PaletteCommand(id: id,
                              title: "Save your \(area.title) run: focus \(FocusQuickStart.lengthText(block))",
                              subtitle: "\(run) in a row  ·  \(left) still to go  ·  \(untilMidnight) until midnight  ·  ⌘K for your usual length",
                              symbol: area.symbol, group: "Ends tonight",
                              keywords: "tonight ends run save area goal \(area.title)",
                              accessory: "Ends tonight", verb: "Start Focus",
                              actions: actions, remember: false) {
            FocusQuickStart.start(label: "", minutes: block, area: area)
        }
    }

    /// Nothing ends tonight: one quiet row, Return opens the Focus screen.
    private static func quietRow(risky: [FocusAreaGoalReminder.AtRisk], sunday: Bool) -> PaletteCommand {
        let subtitle: String
        if sunday {
            subtitle = "Every area goal with a run going is already reached this week"
        } else if risky.isEmpty {
            subtitle = "Runs only end at midnight on Sunday, and none is at risk this week"
        } else {
            let parts = risky.map { "\($0.area.title) \(FocusAreaGoals.text($0.left))" }
            subtitle = "Runs end on Sunday at midnight. Still to reach by then: \(parts.joined(separator: ", "))"
        }
        return PaletteCommand(id: "focus.tonight.none",
                              title: "Nothing ends tonight",
                              subtitle: subtitle,
                              symbol: "checkmark.circle", group: "Ends tonight",
                              keywords: "tonight ends run save area goal",
                              accessory: "Area goals", verb: "Open Focus",
                              actions: [], remember: false) {
            Router.shared.pane = .focus
        }
    }

    /// Puts the rows first, ahead of "Ask Joey" and everything else; anything with the same id is left out.
    static func place(_ rows: [PaletteCommand], into found: [PaletteCommand]) -> [PaletteCommand] {
        guard !rows.isEmpty else { return found }
        let ids = Set(rows.map(\.id))
        return rows + found.filter { !ids.contains($0.id) }
    }
}

/// The switch in Settings, Search, under "Focus from the search box".
struct FocusTonightPaletteSettings: View {
    @AppStorage(FocusTonightPalette.key) private var isOn = true

    var body: some View {
        Toggle("Runs that end tonight when you type \u{201C}tonight\u{201D}", isOn: $isOn)
        Text("On a Sunday, type \u{201C}tonight\u{201D} or \u{201C}what ends tonight?\u{201D} to see the area goal runs that end at midnight. Return starts a block just long enough to save one; ⌘K picks your usual length. Uses the same check as the \u{201C}Ends tonight\u{201D} tags.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

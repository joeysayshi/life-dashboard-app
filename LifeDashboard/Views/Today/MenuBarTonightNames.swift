import SwiftUI

// MARK: - "Tonight" in the menu bar panel's name field

/// Type "tonight" (or "what ends tonight", "save my run") in the menu bar panel's
/// "Name the next block" field on a Sunday and the recent name chips under it swap for the
/// area goal runs that end at midnight, longest run first: "Mind · 40 min · 4 weeks".
/// One click on a chip starts a block on that area just long enough to reach the goal (what's left
/// rounded up to 5 min, 15 min to 2 h, the same as the welcome screen's ▶ and ⌘K's "tonight" rows).
/// Return (or the panel's Start focus button) saves the first one. The block starts unnamed, so it
/// isn't logged as "tonight".
/// Which runs count comes straight from the Sunday reminder's own check
/// (FocusAreaGoalReminder.atRisk(minRun: 1)), so the menu bar, ⌘K, Joey, the Focus screen and the
/// welcome screen always agree. A run that can't be reached before midnight shows greyed out.
/// On other days, or when every run is safe, one quiet line says nothing ends tonight, and Return
/// starts a block named what you typed, as before.
///
/// Switch: Settings, General, "Focus timer", under "Name the next block": "Typing “tonight” shows
/// the runs that end tonight" (UserDefaults menuBar.focusTonight, on). Needs area goals
/// (Focus screen, "Area goals"). Read only; nothing new is saved or sent.
@MainActor
enum MenuBarTonightNames {
    static let key = "menuBar.focusTonight"

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    /// One run at risk, ready to show as a chip.
    struct Run: Identifiable {
        var area: LifeArea
        var weeks: Int
        var atLimit: Bool
        var left: Int
        var block: Int
        /// False when there's more left than time before midnight.
        var canSave: Bool
        var id: String { area.rawValue }
    }

    /// Whether the typed text asks for tonight's runs (same words as ⌘K) and the feature can answer.
    static func asks(_ typed: String) -> Bool {
        isOn && MenuBarFocusName.isOn && FocusAreaGoals.shared.isOn && WeeklyAreaGoals.hasGoals
            && FocusTonightPalette.matches(typed)
    }

    /// The runs that end at midnight tonight, longest first. Empty on other days or when all are safe.
    static func runs(now: Date = Date()) -> [Run] {
        guard Day.weekday(now) == 1 else { return [] }
        let midnight = Calendar.current.startOfDay(for: Day.adding(1, to: now))
        let minutesLeft = max(0, Int(midnight.timeIntervalSince(now) / 60))
        return FocusAreaGoalReminder.shared.atRisk(minRun: 1).map { item in
            Run(area: item.area, weeks: item.run, atLimit: item.atLimit, left: item.left,
                block: WelcomeAreaGoalRuns.blockMinutes(item.left),
                canSave: item.left <= minutesLeft)
        }
    }

    /// The run Return saves: the longest one that can still be reached, if the field asks for tonight.
    static func returnTarget(for typed: String) -> Run? {
        guard asks(typed) else { return nil }
        return runs().first(where: \.canSave)
    }

    /// Starts a block on that area just long enough to reach its goal. The typed "tonight" is cleared
    /// so the block isn't logged under that name.
    static func save(_ run: Run) {
        let timer = FocusTimer.shared
        guard !timer.isActive, run.canSave else { return }
        let memory = FocusAreaMemory.shared
        memory.choose(run.area)
        memory.holdForBlock()
        timer.label = ""
        timer.start(minutes: run.block)
    }
}

/// Shown under the name field in place of the recent name chips while "tonight" is typed.
struct MenuBarTonightNamesRow: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var timer = FocusTimer.shared
    @AppStorage(MenuBarFocusName.key) private var nameOn = true
    @AppStorage(MenuBarTonightNames.key) private var isOn = true

    var body: some View {
        if nameOn && isOn && !timer.isActive && timer.phase == .focus && MenuBarTonightNames.asks(timer.label) {
            let _ = store.data.focus.count
            let runs = MenuBarTonightNames.runs()
            VStack(alignment: .leading, spacing: 6) {
                if runs.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle")
                            .foregroundStyle(Theme.good)
                        Text(Day.weekday(Date()) == 1
                             ? "Nothing ends tonight · every run is safe this week"
                             : "Nothing ends tonight · runs only end on Sunday at midnight")
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "target")
                            .foregroundStyle(Theme.ember)
                        Text(runs.contains(where: \.canSave)
                             ? "Ends tonight · click one to save it, Return saves the first"
                             : "Ends tonight · too late to save these")
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(runs) { run in
                            chip(run)
                        }
                    }
                }
            }
            .animation(.easeOut(duration: 0.15), value: runs.map(\.id))
        }
    }

    private func chip(_ run: MenuBarTonightNames.Run) -> some View {
        let color = run.area.color
        let weeks = FocusAreaGoalRuns.weeksText(run.weeks, atLimit: run.atLimit)
        return Button {
            MenuBarTonightNames.save(run)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                Text(run.area.title)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(run.canSave ? MenuBarFocusName.lengthText(run.block) : "Too late")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.ember.opacity(run.canSave ? 0.12 : 0.05), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.ember.opacity(run.canSave ? 0.35 : 0.15)))
            .contentShape(Capsule())
            .opacity(run.canSave ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!run.canSave)
        .help(run.canSave
              ? "Save your \(run.area.title) run (\(weeks) in a row): focus \(MenuBarFocusName.lengthText(run.block)) on \(run.area.title). \(FocusAreaGoals.text(run.left)) still to go this week."
              : "Your \(run.area.title) run (\(weeks) in a row) needs \(FocusAreaGoals.text(run.left)), more than is left before midnight. It starts again next week.")
        .accessibilityLabel(run.canSave
                            ? "Save \(run.area.title) run, \(run.block) minutes"
                            : "\(run.area.title) run, too late to save tonight")
    }
}

/// The switch, in Settings, General, "Focus timer", under "Name the next block".
struct MenuBarTonightNamesSettings: View {
    @AppStorage(MenuBarFocusName.key) private var nameOn = true
    @AppStorage(MenuBarTonightNames.key) private var isOn = true

    var body: some View {
        if nameOn {
            Toggle("Typing \u{201C}tonight\u{201D} shows the runs that end tonight", isOn: $isOn)
                .help("On a Sunday, type \u{201C}tonight\u{201D} in the name field and the recent name chips swap for the area goal runs that end at midnight. One click (or Return) starts a block just long enough to save one. Uses the same check as the \u{201C}Ends tonight\u{201D} tags.")
        }
    }
}

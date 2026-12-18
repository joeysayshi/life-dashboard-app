import SwiftUI

// MARK: - Area goal runs on the welcome screen

/// Area goal runs on the welcome screen (23 Nov): on Sundays (or the days picked in the settings),
/// a small "Area goals" line under the focus streak in "Today's habits" with a chip per area goal
/// from the Focus screen: "Mind: 4 weeks in a row" once this week is reached, "Mind: 4-week run,
/// 1 h to keep it" while it's still to do, or "Work: 2 h to start a run" when no run is going.
/// Areas that still need time get a small ▶ that starts a block just long enough to reach the goal
/// (what's left, rounded up to 5 minutes, 15 min to 2 h) filed under that area, then goes to the
/// desktop. The numbers come from the Focus screen's "Area goals" panel (FocusAreaGoals.progress
/// for this week, FocusAreaGoalRuns.runs for the runs), so they always agree, the block running
/// now included. Shows nothing without area goals.
/// Switch: Tap In screen, "Customise the welcome screen", Today's habits
/// (UserDefaults welcome.areaGoalRuns, on; welcome.areaGoalRunsDays: sunday, weekend or everyDay).
/// Nothing new is saved or sent anywhere.
@MainActor
enum WelcomeAreaGoalRuns {
    static let onKey = "welcome.areaGoalRuns"
    static let daysKey = "welcome.areaGoalRunsDays"

    /// Which days the line shows on.
    enum Days: String, CaseIterable, Identifiable {
        case sunday, weekend, everyDay
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sunday: return "On Sundays"
            case .weekend: return "Saturdays and Sundays"
            case .everyDay: return "Every day"
            }
        }
        func includes(_ date: Date) -> Bool {
            let weekday = Day.calendar.component(.weekday, from: date) // 1 = Sunday, 7 = Saturday
            switch self {
            case .sunday: return weekday == 1
            case .weekend: return weekday == 1 || weekday == 7
            case .everyDay: return true
            }
        }
    }

    static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
    static var days: Days {
        Days(rawValue: UserDefaults.standard.string(forKey: daysKey) ?? "") ?? .sunday
    }

    /// One chip: an area goal with this week's progress and its run.
    struct Item: Identifiable {
        var area: LifeArea
        var left: Int
        var reached: Bool
        /// Weeks in a row before this one (or including it, once reached).
        var run: Int
        var atLimit: Bool
        var id: String { area.rawValue }
    }

    /// The chips to show today, or empty when the line shouldn't show.
    static func items(on date: Date = Date()) -> [Item] {
        guard isOn, days.includes(date), WeeklyAreaGoals.hasGoals else { return [] }
        let progress = FocusAreaGoals.shared.progress(store: AppStore.shared, timer: FocusTimer.shared).rings
        let runs = FocusAreaGoalRuns.runs()
        return progress.map { ring in
            let run = runs[ring.area.rawValue]
            return Item(area: ring.area, left: ring.left, reached: ring.reached,
                        run: run?.current ?? 0, atLimit: run?.atLimit ?? false)
        }
    }

    /// "4 weeks in a row", "4-week run, 1 h to keep it", "2 h to start a run".
    static func line(_ item: Item) -> String {
        let weeks = FocusAreaGoalRuns.weeksText(item.run, atLimit: item.atLimit)
        if item.reached {
            return item.run >= 2 ? "\(weeks) in a row" : "reached this week"
        }
        let left = FocusAreaGoals.text(item.left)
        if item.run > 0 {
            return "\(item.run)\(item.atLimit ? "+" : "")-week run, \(left) to keep it"
        }
        return "\(left) to start a run"
    }

    /// The block the ▶ starts: what's left, rounded up to 5 minutes, between 15 min and 2 h.
    static func blockMinutes(_ left: Int) -> Int {
        min(120, max(15, ((left + 4) / 5) * 5))
    }

    /// The heading's summary: "2 of 3 reached" or "all reached".
    static func summary(_ items: [Item]) -> String {
        let reached = items.filter(\.reached).count
        if reached == items.count { return items.count == 1 ? "Reached" : "All \(items.count) reached" }
        return "\(reached) of \(items.count) reached"
    }
}

/// The line itself, under the focus streak in WelcomeHabitsRow.
struct WelcomeAreaGoalRunsRow: View {
    @ObservedObject private var goals = FocusAreaGoals.shared
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var focusGoal = FocusGoal.shared
    @AppStorage(WelcomeAreaGoalRuns.onKey) private var on = true
    @AppStorage(WelcomeAreaGoalRuns.daysKey) private var daysRaw = WelcomeAreaGoalRuns.Days.sunday.rawValue
    // "Ends tonight" (TapIn/WelcomeAreaGoalTonight.swift): runs at risk first on Sunday evening.
    @AppStorage(WelcomeAreaGoalTonight.onKey) private var tonightOn = true
    @AppStorage(WelcomeAreaGoalTonight.fromKey) private var tonightFrom = WelcomeAreaGoalTonight.defaultFrom
    /// Closes the welcome screen (used by ▶ and "Open Focus").
    let close: () -> Void

    var body: some View {
        // Reads the focus goal's 20-second tick so the minutes follow the running block.
        let _ = focusGoal.tick
        let _ = (on, daysRaw, tonightOn, tonightFrom)
        let items = WelcomeAreaGoalRuns.items()
        if !items.isEmpty {
            let tonight = WelcomeAreaGoalTonight.areas()
            content(WelcomeAreaGoalTonight.ordered(items, tonight: tonight), tonight: tonight)
        }
    }

    private func content(_ items: [WelcomeAreaGoalRuns.Item], tonight: [LifeArea]) -> some View {
        let urgent = !tonight.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label {
                    Text("Area goals this week")
                } icon: {
                    Image(systemName: "target")
                        .foregroundStyle(urgent ? Theme.ember : Color.secondary)
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
                Text(WelcomeAreaGoalRuns.summary(items))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(items.allSatisfy(\.reached) ? Theme.good : Color.secondary)
                    .contentTransition(.numericText())
                if urgent {
                    Text("· " + WelcomeAreaGoalTonight.headline(tonight.count))
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.ember)
                        .help("Reached last week but not yet this week, so the run of weeks in a row ends at midnight unless you reach it")
                }
                Spacer(minLength: 0)
                Button {
                    Router.shared.pane = .focus
                    close()
                    TapIn.openMainWindow()
                } label: {
                    Label("Area goals", systemImage: Pane.focus.symbol)
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Open the Focus screen to see each goal's ring and change the targets")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], alignment: .leading, spacing: 8) {
                ForEach(items) { item in
                    chip(item, endsTonight: tonight.contains(item.area))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(urgent ? Theme.ember.opacity(0.08) : Color.primary.opacity(0.04))
        )
        .overlay {
            if urgent {
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .strokeBorder(Theme.ember.opacity(0.25))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: items.filter(\.reached).count)
        .animation(.easeOut(duration: 0.2), value: tonight.count)
    }

    private func chip(_ item: WelcomeAreaGoalRuns.Item, endsTonight: Bool = false) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(item.area.color)
                .frame(width: 8, height: 8)
            if item.reached || item.run >= 2 {
                Image(systemName: item.reached ? "flame.fill" : "flame")
                    .font(.caption)
                    .foregroundStyle(item.reached ? Theme.ember : Color.secondary)
            }
            (Text(item.area.title).fontWeight(.semibold) + Text(": " + WelcomeAreaGoalRuns.line(item)))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(item.reached ? Theme.good : Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            if endsTonight {
                MenuBarEndsTonightTag()
            }
            Spacer(minLength: 0)
            if !item.reached && !timer.isActive {
                let minutes = WelcomeAreaGoalRuns.blockMinutes(item.left)
                Button {
                    FocusQuickStart.start(label: "", minutes: minutes, area: item.area)
                    close()
                } label: {
                    Image(systemName: "play.fill")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(item.area.color)
                .help("Start a \(minutes)-minute focus block on \(item.area.title) now, enough to reach this week's goal, and go to your desktop")
                .accessibilityLabel("Start \(minutes) minutes on \(item.area.title)")
            }
        }
        .help(helpText(item))
        .accessibilityElement(children: .combine)
    }

    private func helpText(_ item: WelcomeAreaGoalRuns.Item) -> String {
        let target = goals.target(for: item.area).map { FocusAreaGoals.text($0) } ?? ""
        var text = "\(item.area.title): \(target) a week. "
        if item.reached {
            text += "Reached this week"
            if item.run >= 2 { text += ", \(FocusAreaGoalRuns.weeksText(item.run, atLimit: item.atLimit)) in a row" }
            text += "."
        } else {
            text += "\(FocusAreaGoals.text(item.left)) to go by the end of Sunday"
            text += item.run > 0 ? " to make it \(FocusAreaGoalRuns.weeksText(item.run + 1)) in a row." : " to start a run."
        }
        return text + " Counts the block running now."
    }
}

/// The switch and the days picker, inside WelcomeHabitsSettings.
struct WelcomeAreaGoalRunsSettings: View {
    @AppStorage(WelcomeAreaGoalRuns.onKey) private var on = true
    @AppStorage(WelcomeAreaGoalRuns.daysKey) private var daysRaw = WelcomeAreaGoalRuns.Days.sunday.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $on) {
                Label("Show area goal runs and what's left to keep them", systemImage: "target")
            }
            .help("A line under the focus streak with each area goal from the Focus screen: \"Mind: 4-week run, 1 h to keep it\", with a ▶ to start a block just long enough. Needs at least one area goal (Focus screen, Area goals).")
            if on {
                Picker("Show it", selection: $daysRaw) {
                    ForEach(WelcomeAreaGoalRuns.Days.allCases) { days in
                        Text(days.title).tag(days.rawValue)
                    }
                }
                .fixedSize()
                .padding(.leading, 22)
                .help("Sunday is the last day to reach a week's goals, so that's the default.")
                WelcomeAreaGoalTonightSettings()
                    .padding(.leading, 22)
            }
        }
    }
}

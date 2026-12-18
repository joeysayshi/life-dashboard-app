import SwiftUI

// MARK: - Area goal runs in the menu bar panel

/// Area goal runs in the menu bar panel (23 Nov): on Sundays (or the days picked in Settings), a
/// small "Area goals" block under the focus goal ring in the menu bar panel. It lists the area goals
/// still to reach this week ("Mind: 4-week run, 1 h to keep it", "Work: 2 h to start a run"), each
/// with a ▶ that starts a focus block on that area just long enough to reach the goal (what's left,
/// rounded up to 5 minutes, 15 min to 2 h, same as the welcome screen), and one line for the goals
/// already reached ("Reached: Health, 3 weeks in a row"). The numbers come from the Focus screen's
/// "Area goals" panel (FocusAreaGoals.progress and FocusAreaGoalRuns.runs, through
/// WelcomeAreaGoalRuns' wording), so they always agree, the block running now included.
/// Shows nothing without area goals.
/// Switch: Settings, General, "Focus timer" (UserDefaults menuBar.areaGoalRuns, on;
/// menuBar.areaGoalRunsDays: sunday, weekend or everyDay). Nothing new is saved or sent anywhere.
@MainActor
enum MenuBarAreaGoalRuns {
    static let onKey = "menuBar.areaGoalRuns"
    static let daysKey = "menuBar.areaGoalRunsDays"

    static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
    static var days: WelcomeAreaGoalRuns.Days {
        WelcomeAreaGoalRuns.Days(rawValue: UserDefaults.standard.string(forKey: daysKey) ?? "") ?? .sunday
    }

    /// The area goals to show today, or empty when the block shouldn't show.
    /// Built like the welcome screen's chips but with this panel's own switch and days.
    /// `force` (used while the Sunday-evening target shows, MenuBarAreaGoalUrgent) skips the switch and days.
    static func items(on date: Date = Date(), force: Bool = false) -> [WelcomeAreaGoalRuns.Item] {
        guard force || (isOn && days.includes(date)), WeeklyAreaGoals.hasGoals else { return [] }
        let progress = FocusAreaGoals.shared.progress(store: AppStore.shared, timer: FocusTimer.shared).rings
        let runs = FocusAreaGoalRuns.runs()
        return progress.map { ring in
            let run = runs[ring.area.rawValue]
            return WelcomeAreaGoalRuns.Item(area: ring.area, left: ring.left, reached: ring.reached,
                                            run: run?.current ?? 0, atLimit: run?.atLimit ?? false)
        }
    }

    /// "Reached: Health, 3 weeks in a row · Work" for the goals already done this week.
    static func reachedLine(_ items: [WelcomeAreaGoalRuns.Item]) -> String? {
        let reached = items.filter(\.reached)
        guard !reached.isEmpty else { return nil }
        let parts = reached.map { item -> String in
            item.run >= 2
                ? "\(item.area.title), \(FocusAreaGoalRuns.weeksText(item.run, atLimit: item.atLimit)) in a row"
                : item.area.title
        }
        return "Reached: " + parts.joined(separator: " · ")
    }
}

/// The block itself, under FocusGoalMenuRow in MenuBarView.
/// Placed twice: once at the top of the panel (atTop, shown only while the Sunday-evening target is
/// showing, MenuBarAreaGoalUrgent) and once in its usual place, which steps aside while the top one shows.
struct MenuBarAreaGoalRunsRow: View {
    /// True for the copy at the top of the panel.
    var atTop: Bool = false
    @ObservedObject private var goals = FocusAreaGoals.shared
    @ObservedObject private var dot = MenuBarAreaGoalDot.shared
    @AppStorage(MenuBarAreaGoalUrgent.onKey) private var topOn = true
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var focusGoal = FocusGoal.shared
    @AppStorage(MenuBarAreaGoalRuns.onKey) private var on = true
    @AppStorage(MenuBarAreaGoalRuns.daysKey) private var daysRaw = WelcomeAreaGoalRuns.Days.sunday.rawValue
    /// Opens the main window on the Focus screen.
    let openFocus: () -> Void

    var body: some View {
        // Reads the focus goal's 20-second tick so the minutes follow the running block.
        let _ = focusGoal.tick
        let _ = (on, daysRaw, topOn, dot.count, dot.areas)
        let urgent = MenuBarAreaGoalUrgent.isActive
        if atTop == urgent {
            let items = MenuBarAreaGoalRuns.items(force: urgent)
            if !items.isEmpty {
                if urgent {
                    content(items, urgent: true)
                        .padding(8)
                        .background(Theme.ember.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.ember.opacity(0.25)))
                } else {
                    content(items, urgent: false)
                }
            }
        }
    }

    private func content(_ items: [WelcomeAreaGoalRuns.Item], urgent: Bool) -> some View {
        // While the target shows, the runs that end tonight come first.
        let toDo = items.filter { !$0.reached }.enumerated().sorted { a, b in
            let ea = urgent && MenuBarAreaGoalUrgent.endsTonight(a.element.area)
            let eb = urgent && MenuBarAreaGoalUrgent.endsTonight(b.element.area)
            return ea != eb ? ea : a.offset < b.offset
        }.map(\.element)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "target")
                    .foregroundStyle(urgent ? Theme.ember : Color.secondary)
                    .frame(width: 22)
                Text("Area goals")
                    .font(.callout)
                Text(WelcomeAreaGoalRuns.summary(items))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(toDo.isEmpty ? Theme.good : Color.secondary)
                Spacer(minLength: 4)
                Button {
                    openFocus()
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Open the Focus screen to see each goal's ring and change the targets")
                .accessibilityLabel("Open area goals on the Focus screen")
            }
            ForEach(toDo) { item in
                row(item, endsTonight: urgent && MenuBarAreaGoalUrgent.endsTonight(item.area))
            }
            if let reached = MenuBarAreaGoalRuns.reachedLine(items) {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.ember)
                        .frame(width: 22)
                    Text(reached)
                        .font(.caption)
                        .foregroundStyle(Theme.good)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .help(reached)
            }
        }
    }

    private func row(_ item: WelcomeAreaGoalRuns.Item, endsTonight: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(item.area.color)
                .frame(width: 8, height: 8)
                .frame(width: 22)
            (Text(item.area.title).fontWeight(.semibold) + Text(": " + WelcomeAreaGoalRuns.line(item)))
                .font(.caption)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.tail)
            if endsTonight {
                MenuBarEndsTonightTag()
            }
            Spacer(minLength: 4)
            if !timer.isActive {
                let minutes = WelcomeAreaGoalRuns.blockMinutes(item.left)
                Button {
                    FocusQuickStart.start(label: "", minutes: minutes, area: item.area)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill")
                        Text(FocusAreaGoals.text(minutes))
                            .monospacedDigit()
                    }
                    .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(item.area.color)
                .help("Start a \(minutes)-minute focus block on \(item.area.title) now, enough to reach this week's goal")
                .accessibilityLabel("Start \(minutes) minutes on \(item.area.title)")
            }
        }
        .help(helpText(item))
    }

    private func helpText(_ item: WelcomeAreaGoalRuns.Item) -> String {
        let target = goals.target(for: item.area).map { FocusAreaGoals.text($0) } ?? ""
        var text = "\(item.area.title): \(target) a week. \(FocusAreaGoals.text(item.left)) to go by the end of Sunday"
        text += item.run > 0 ? " to make it \(FocusAreaGoalRuns.weeksText(item.run + 1)) in a row." : " to start a run."
        return text + " Counts the block running now."
    }
}

/// The switch and the days picker, in Settings, General, "Focus timer".
struct MenuBarAreaGoalRunsSettings: View {
    @AppStorage(MenuBarAreaGoalRuns.onKey) private var on = true
    @AppStorage(MenuBarAreaGoalRuns.daysKey) private var daysRaw = WelcomeAreaGoalRuns.Days.sunday.rawValue

    var body: some View {
        Toggle("Area goals still to reach in the menu bar panel", isOn: $on)
            .help("Under the focus goal ring in the menu bar panel: each area goal from the Focus screen that isn't reached yet this week (\"Mind: 4-week run, 1 h to keep it\") with a ▶ to start a block just long enough. Needs at least one area goal (Focus screen, Area goals).")
        if on {
            Picker("Show area goals", selection: $daysRaw) {
                ForEach(WelcomeAreaGoalRuns.Days.allCases) { days in
                    Text(days.title).tag(days.rawValue)
                }
            }
            .help("Sunday is the last day to reach a week's goals, so that's the default.")
        }
    }
}

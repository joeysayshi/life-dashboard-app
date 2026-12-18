import SwiftUI

// MARK: - Area goals

/// "Area goals" on the Focus screen (22 Nov): a weekly focus target for each life area you
/// care about (for example 5 h of Mind), each with a little ring that fills as the week's
/// blocks in that area add up. The minutes come from the same count as "Focus by area"
/// (AppStore.data.focus plus the block running now). Only the switch and the targets are
/// kept, in UserDefaults (focusAreaGoals.*); nothing goes online.
@MainActor
final class FocusAreaGoals: ObservableObject {
    static let shared = FocusAreaGoals()

    private enum K {
        static let on = "focusAreaGoals.on"
        static let targets = "focusAreaGoals.targets"
        static let pace = "focusAreaGoals.pace"
    }

    /// Show the panel's rings (on by default; nothing shows until a goal is set).
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on) } }
    /// Say whether each area is ahead of or behind an even pace for the week (on).
    @Published var showPace: Bool { didSet { defaults.set(showPace, forKey: K.pace) } }
    /// Weekly target in minutes, by LifeArea raw value. An area without one has no ring.
    @Published private(set) var targets: [String: Int] = [:]

    private let defaults = UserDefaults.standard

    /// Ready-made targets offered in the menus, in hours.
    static let presetHours: [Double] = [1, 2, 3, 4, 5, 6, 8, 10, 15, 20]

    private init() {
        let d = UserDefaults.standard
        isOn = d.object(forKey: K.on) as? Bool ?? true
        showPace = d.object(forKey: K.pace) as? Bool ?? true
        if let saved = d.dictionary(forKey: K.targets) as? [String: Int] {
            // Keep only areas that still exist.
            targets = saved.filter { LifeArea(rawValue: $0.key) != nil && $0.value > 0 }
        }
    }

    func target(for area: LifeArea) -> Int? {
        targets[area.rawValue]
    }

    /// Sets (or with nil, removes) the weekly target for an area.
    func setTarget(_ minutes: Int?, for area: LifeArea) {
        if let minutes, minutes > 0 {
            targets[area.rawValue] = minutes
        } else {
            targets[area.rawValue] = nil
        }
        defaults.set(targets, forKey: K.targets)
    }

    /// Areas with a goal, in the usual LifeArea order.
    var areasWithGoals: [LifeArea] {
        LifeArea.allCases.filter { targets[$0.rawValue] != nil }
    }

    var areasWithoutGoals: [LifeArea] {
        LifeArea.allCases.filter { targets[$0.rawValue] == nil }
    }

    /// One ring: an area, its target and this week's minutes so far.
    struct Progress: Identifiable {
        var area: LifeArea
        var target: Int
        var done: Int
        /// Minutes an even pace would have reached by the end of today.
        var paceMinutes: Int
        var id: String { area.rawValue }
        var fraction: Double { target > 0 ? Double(done) / Double(target) : 0 }
        var reached: Bool { done >= target }
        var left: Int { max(0, target - done) }
    }

    /// This week's progress for every area with a goal.
    func progress(store: AppStore, timer: FocusTimer) -> (rings: [Progress], days: Int) {
        let week = FocusAreaBreakdown.shared.week(0, store: store, timer: timer)
        var minutes: [String: Int] = [:]
        for line in week.lines {
            if let area = line.area { minutes[area.rawValue] = line.minutes }
        }
        let rings = areasWithGoals.map { area -> Progress in
            let target = targets[area.rawValue] ?? 0
            let pace = Int((Double(target) * Double(week.days) / 7).rounded())
            return Progress(area: area, target: target, done: minutes[area.rawValue] ?? 0, paceMinutes: pace)
        }
        return (rings, week.days)
    }

    /// "1 h", "1.5 h", "45 min".
    static func text(_ minutes: Int) -> String {
        FocusAreaBreakdown.text(minutes)
    }
}

// MARK: - Panel

/// The "Area goals" panel on the Focus screen, under "Focus by area".
struct FocusAreaGoalsPanel: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var goals = FocusAreaGoals.shared
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var goal = FocusGoal.shared
    @State private var showSettings = false
    /// Show how many weeks in a row each goal has been reached (FocusAreaGoalRuns, on).
    @AppStorage(FocusAreaGoalRuns.key) private var showRuns = true
    // "Ends tonight" (Views/Today/FocusAreaGoalTonight.swift): runs at risk first on Sunday evening.
    @AppStorage(FocusAreaGoalTonight.onKey) private var tonightOn = true
    @AppStorage(FocusAreaGoalTonight.fromKey) private var tonightFrom = FocusAreaGoalTonight.defaultFrom

    var body: some View {
        let _ = goal.tick
        let result = goals.progress(store: store, timer: timer)
        let runs = showRuns && goals.isOn ? FocusAreaGoalRuns.runs() : [:]
        let _ = (tonightOn, tonightFrom)
        let tonight = goals.isOn && !result.rings.isEmpty ? FocusAreaGoalTonight.areas() : []
        Panel("Area goals") {
            HStack(spacing: 8) {
                if goals.isOn && !goals.areasWithoutGoals.isEmpty {
                    addMenu
                }
                Toggle("Show", isOn: $goals.isOn)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .help("A weekly focus target for each life area, with a ring for each")
            }
        } content: {
            if !goals.isOn {
                Text("Hidden. Switch it on to set a weekly focus target for an area, like 5 h of Mind.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if result.rings.isEmpty {
                VStack(spacing: 12) {
                    EmptyHint(symbol: "target",
                              title: "No area goals yet",
                              message: "Give an area a weekly target, like 5 h of Mind or 3 h of Health, and a ring here fills as you focus on it.")
                    addMenu
                }
                .frame(maxWidth: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    Text(summary(result.rings, days: result.days))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if !tonight.isEmpty {
                        FocusAreaGoalTonightLine(tonight: tonight)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 12)], spacing: 12) {
                        ForEach(FocusAreaGoalTonight.ordered(result.rings, tonight: tonight)) { ring in
                            card(ring, run: runs[ring.area.rawValue], endsTonight: tonight.contains(ring.area))
                        }
                    }
                    .animation(.easeOut(duration: 0.2), value: tonight.count)
                    footer
                }
            }
        }
    }

    // MARK: Pieces

    private var addMenu: some View {
        Menu {
            ForEach(goals.areasWithoutGoals) { area in
                Menu {
                    ForEach(FocusAreaGoals.presetHours, id: \.self) { hours in
                        Button("\(hours.trimmed) h a week") {
                            goals.setTarget(Int(hours * 60), for: area)
                        }
                    }
                } label: {
                    Label(area.title, systemImage: area.symbol)
                }
            }
        } label: {
            Label("Add a goal", systemImage: "plus")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .controlSize(.small)
        .help("Set a weekly focus target for an area")
    }

    private func summary(_ rings: [FocusAreaGoals.Progress], days: Int) -> String {
        let reached = rings.filter(\.reached).count
        var parts: [String] = []
        parts.append(reached == rings.count
                     ? (rings.count == 1 ? "Goal reached this week" : "All \(rings.count) goals reached this week")
                     : "\(reached) of \(rings.count) reached this week")
        let left = rings.reduce(0) { $0 + $1.left }
        if left > 0 { parts.append("\(FocusAreaGoals.text(left)) still to go") }
        let daysLeft = max(0, 7 - days)
        parts.append(daysLeft == 0 ? "last day of the week" : (daysLeft == 1 ? "1 more day after today" : "\(daysLeft) more days after today"))
        return parts.joined(separator: ", ")
    }

    private func card(_ ring: FocusAreaGoals.Progress, run: FocusAreaGoalRuns.Run? = nil, endsTonight: Bool = false) -> some View {
        // A ring whose run ends tonight gets a block just long enough to reach the goal.
        let blockMinutes = endsTonight ? WelcomeAreaGoalRuns.blockMinutes(ring.left) : max(1, store.data.settings.focusMinutes)
        return VStack(spacing: 8) {
            ZStack {
                ProgressRing(progress: ring.fraction, color: ring.area.color, lineWidth: 8)
                VStack(spacing: 0) {
                    if ring.reached {
                        Image(systemName: "checkmark")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(ring.area.color)
                    } else {
                        Text("\(Int((min(ring.fraction, 1) * 100).rounded()))%")
                            .font(.stat(18, weight: .medium))
                    }
                }
            }
            .frame(width: 76, height: 76)
            .accessibilityHidden(true)

            HStack(spacing: 5) {
                Image(systemName: ring.area.symbol)
                    .foregroundStyle(ring.area.color)
                Text(ring.area.title)
                    .font(.callout.weight(.medium))
            }
            if endsTonight {
                MenuBarEndsTonightTag()
            }
            Text("\(FocusAreaGoals.text(ring.done)) of \(FocusAreaGoals.text(ring.target))")
                .font(.caption)
                .monospacedDigit()
            Text(statusLine(ring))
                .font(.caption)
                .foregroundStyle(ring.reached ? Theme.good : Color.secondary)
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if let run {
                FocusAreaGoalRunView(run: run)
            }

            HStack(spacing: 6) {
                Button {
                    startBlock(for: ring.area, minutes: blockMinutes)
                } label: {
                    Image(systemName: "play.fill")
                }
                .buttonStyle(.borderless)
                .disabled(timer.isActive)
                .help(timer.isActive ? "A block is already running"
                      : (endsTonight ? "Start a \(blockMinutes) min \(ring.area.title) block, just long enough to keep the run going"
                                     : "Start a \(blockMinutes) min \(ring.area.title) block"))

                Menu {
                    ForEach(FocusAreaGoals.presetHours, id: \.self) { hours in
                        Button {
                            goals.setTarget(Int(hours * 60), for: ring.area)
                        } label: {
                            if Int(hours * 60) == ring.target {
                                Label("\(hours.trimmed) h a week", systemImage: "checkmark")
                            } else {
                                Text("\(hours.trimmed) h a week")
                            }
                        }
                    }
                    Divider()
                    Button("Remove this goal", role: .destructive) {
                        goals.setTarget(nil, for: ring.area)
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Change or remove the \(ring.area.title) goal")
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ring.area.color.opacity(ring.reached ? 0.10 : 0.05))
        )
        .overlay {
            if endsTonight {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Theme.ember.opacity(0.45), lineWidth: 1.5)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(ring.area.title): \(FocusAreaGoals.text(ring.done)) of \(FocusAreaGoals.text(ring.target)) this week. \(statusLine(ring))\(endsTonight ? ". Run ends tonight" : "")")
    }

    private func statusLine(_ ring: FocusAreaGoals.Progress) -> String {
        if ring.reached {
            let over = ring.done - ring.target
            return over > 0 ? "Reached, \(FocusAreaGoals.text(over)) over" : "Reached"
        }
        var line = "\(FocusAreaGoals.text(ring.left)) to go"
        if goals.showPace {
            let gap = ring.done - ring.paceMinutes
            if gap >= 0 {
                line += ", on pace"
            } else {
                line += ", \(FocusAreaGoals.text(-gap)) behind"
            }
        }
        return line
    }

    private var footer: some View {
        DisclosureGroup(isExpanded: $showSettings) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Say if an area is on pace or behind for the week", isOn: $goals.showPace)
                Toggle("Show how many weeks in a row each goal was reached", isOn: $showRuns)
                    .help("A dot for each of the last 8 weeks and the run so far, under each ring")
                // Sunday evening reminder when a run would end (Views/Today/FocusAreaGoalReminder.swift, off by default).
                FocusAreaGoalReminderSettings()
                // "Ends tonight" on Sunday evening (Views/Today/FocusAreaGoalTonight.swift, on).
                FocusAreaGoalTonightSettings()
                // Ask Joey "what ends tonight?" (Views/Today/FocusAreaGoalTonightAsk.swift, on).
                FocusAreaGoalTonightAskSettings()
                Text("A week runs from the start of the week to today, the same as \"Focus by area\". Only blocks with that area count; give untagged blocks an area there. Kept on this Mac; nothing goes online.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)
        } label: {
            Text("Settings")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    /// Starts a block on this area (the usual length, or just long enough when its run ends tonight),
    /// the same way "focus essay 45" in ⌘K does.
    private func startBlock(for area: LifeArea, minutes: Int) {
        FocusQuickStart.start(label: "", minutes: max(1, minutes), area: area)
    }
}

import SwiftUI

// MARK: - Focus by area

/// "Focus by area" on the Focus screen (22 Nov): where a week's focus time went, split by
/// life area (Work, Health, Mind…), with the same days of the week before to compare and
/// a quick way to give an area to blocks logged without one.
/// Reads AppStore.data.focus (plus the block running now, for this week). Only the
/// switches are kept, in UserDefaults (focusByArea.*); nothing goes online.
@MainActor
final class FocusAreaBreakdown: ObservableObject {
    static let shared = FocusAreaBreakdown()

    private enum K {
        static let on = "focusByArea.on"
        static let untagged = "focusByArea.untagged"
        static let compare = "focusByArea.compare"
    }

    /// Show the panel at all (on by default).
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on) } }
    /// Show this week's blocks without an area, with a menu to give them one (on).
    @Published var showUntagged: Bool { didSet { defaults.set(showUntagged, forKey: K.untagged) } }
    /// Show the change against the same days of the week before (on).
    @Published var compare: Bool { didSet { defaults.set(compare, forKey: K.compare) } }

    private let defaults = UserDefaults.standard

    private init() {
        let d = UserDefaults.standard
        isOn = d.object(forKey: K.on) as? Bool ?? true
        showUntagged = d.object(forKey: K.untagged) as? Bool ?? true
        compare = d.object(forKey: K.compare) as? Bool ?? true
    }

    /// One row of the breakdown: an area (nil = blocks without one) and its minutes.
    struct Line: Identifiable {
        var area: LifeArea?
        var minutes: Int
        var blocks: Int
        var before: Int
        var id: String { area?.rawValue ?? "none" }
        var title: String { area?.title ?? "No area" }
        var symbol: String { area?.symbol ?? "questionmark.circle" }
        var color: Color { area?.color ?? Color.secondary }
    }

    struct Week {
        var start: Date
        /// How many days of the week count (all 7 for past weeks, up to today for this one).
        var days: Int
        var lines: [Line]
        var total: Int
        var totalBefore: Int
        var untagged: [FocusSession]
        var runningMinutes: Int
    }

    /// The breakdown for the week `weeksBack` weeks ago (0 = this week).
    func week(_ weeksBack: Int, store: AppStore, timer: FocusTimer) -> Week {
        let thisWeek = Day.startOfWeek()
        let start = Day.adding(-7 * weeksBack, to: thisWeek)
        let days = weeksBack == 0 ? min(7, Day.daysBetween(start, Day.start()) + 1) : 7
        let end = Day.adding(days, to: start)
        let beforeStart = Day.adding(-7, to: start)
        let beforeEnd = Day.adding(days, to: beforeStart)

        let now = store.data.focus.filter { $0.start >= start && $0.start < end }
        let then = store.data.focus.filter { $0.start >= beforeStart && $0.start < beforeEnd }

        var minutes: [String: Int] = [:]
        var blocks: [String: Int] = [:]
        var before: [String: Int] = [:]
        for s in now {
            minutes[s.area?.rawValue ?? "none", default: 0] += s.minutes
            blocks[s.area?.rawValue ?? "none", default: 0] += 1
        }
        for s in then { before[s.area?.rawValue ?? "none", default: 0] += s.minutes }

        // The block running now counts for this week, under the area picked on the timer.
        var running = 0
        if weeksBack == 0, timer.isActive, timer.phase == .focus, timer.elapsedMinutes > 0 {
            running = timer.elapsedMinutes
            minutes[timer.area?.rawValue ?? "none", default: 0] += running
        }

        let areas: [LifeArea?] = LifeArea.allCases.map { Optional($0) } + [nil]
        let lines = areas.compactMap { area -> Line? in
            let key = area?.rawValue ?? "none"
            let m = minutes[key] ?? 0
            let b = before[key] ?? 0
            guard m > 0 || b > 0 else { return nil }
            return Line(area: area, minutes: m, blocks: blocks[key] ?? 0, before: b)
        }
        .sorted { a, b in
            // Biggest first; "No area" always last.
            if (a.area == nil) != (b.area == nil) { return b.area == nil }
            return a.minutes != b.minutes ? a.minutes > b.minutes : a.before > b.before
        }

        return Week(start: start, days: days, lines: lines,
                    total: lines.reduce(0) { $0 + $1.minutes },
                    totalBefore: lines.reduce(0) { $0 + $1.before },
                    untagged: now.filter { $0.area == nil }.sorted { $0.start > $1.start },
                    runningMinutes: running)
    }

    /// "45 min", "2 h", "3.5 h".
    static func text(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        return "\((Double(minutes) / 60).trimmed) h"
    }

    /// "+40 min", "−1.5 h", "same".
    static func change(_ minutes: Int) -> String {
        if minutes == 0 { return "same" }
        return (minutes > 0 ? "+" : "−") + text(abs(minutes))
    }
}

// MARK: - Panel

/// The "Focus by area" panel on the Focus screen, under the 3-week chart.
struct FocusByAreaPanel: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var prefs = FocusAreaBreakdown.shared
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var goal = FocusGoal.shared
    @State private var weeksBack = 0
    @State private var hovered: String? = nil
    @State private var showSettings = false

    private let maxWeeksBack = 12

    var body: some View {
        let _ = goal.tick
        let week = prefs.week(weeksBack, store: store, timer: timer)
        Panel("Focus by area") {
            HStack(spacing: 6) {
                if prefs.isOn {
                    Button {
                        weeksBack = min(maxWeeksBack, weeksBack + 1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .disabled(weeksBack >= maxWeeksBack)
                    .help("The week before")
                    Text(weekTitle(week))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(minWidth: 84)
                    Button {
                        weeksBack = max(0, weeksBack - 1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.borderless)
                    .disabled(weeksBack == 0)
                    .help("The week after")
                }
                Toggle("Show", isOn: $prefs.isOn)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .help("Show where your focus time went, by life area")
            }
        } content: {
            if !prefs.isOn {
                Text("Hidden. Switch it on to see where your focus time goes each week.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if week.total == 0 && week.totalBefore == 0 {
                EmptyHint(symbol: "square.stack.3d.up",
                          title: weeksBack == 0 ? "No focus blocks this week yet" : "No focus blocks that week",
                          message: "Pick an area on the timer (Work, Health, Mind…) before you start, and this shows where the time went.")
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    headline(week)
                    if week.total > 0 {
                        stackedBar(week)
                    }
                    VStack(spacing: 8) {
                        ForEach(week.lines) { line in
                            row(line, week: week)
                        }
                    }
                    if prefs.showUntagged && !week.untagged.isEmpty {
                        untagged(week)
                    }
                    footer(week)
                }
            }
        }
    }

    // MARK: Pieces

    private func weekTitle(_ week: FocusAreaBreakdown.Week) -> String {
        switch weeksBack {
        case 0: return "This week"
        case 1: return "Last week"
        default:
            let last = Day.adding(6, to: week.start)
            return "\(week.start.formatted(.dateTime.day().month(.abbreviated)))–\(last.formatted(.dateTime.day().month(.abbreviated)))"
        }
    }

    @ViewBuilder
    private func headline(_ week: FocusAreaBreakdown.Week) -> some View {
        let tagged = week.lines.filter { $0.area != nil && $0.minutes > 0 }
        VStack(alignment: .leading, spacing: 3) {
            if let top = tagged.first, week.total > 0 {
                let share = Int((Double(top.minutes) / Double(week.total) * 100).rounded())
                (Text("Most went to ") + Text(top.title).foregroundColor(top.color).bold() + Text(" (\(share)%)"))
                    .font(.title3)
            } else if week.total > 0 {
                Text("None of these blocks has an area yet")
                    .font(.title3)
            } else {
                Text("No focus logged")
                    .font(.title3)
            }
            Text(summaryLine(week))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func summaryLine(_ week: FocusAreaBreakdown.Week) -> String {
        var parts = ["\(FocusAreaBreakdown.text(week.total)) of focus"]
        let areas = week.lines.filter { $0.area != nil && $0.minutes > 0 }.count
        if areas > 0 { parts.append(areas == 1 ? "in 1 area" : "across \(areas) areas") }
        if weeksBack == 0 && week.days < 7 { parts.append("\(week.days) of 7 days so far") }
        if prefs.compare && week.totalBefore > 0 {
            parts.append("\(FocusAreaBreakdown.change(week.total - week.totalBefore)) on the same days of the week before")
        }
        if week.runningMinutes > 0 { parts.append("includes the block running now") }
        return parts.joined(separator: ", ")
    }

    private func stackedBar(_ week: FocusAreaBreakdown.Week) -> some View {
        let shown = week.lines.filter { $0.minutes > 0 }
        return GeometryReader { geo in
            let spacing: CGFloat = 2
            let usable = max(0, geo.size.width - spacing * CGFloat(max(0, shown.count - 1)))
            HStack(spacing: spacing) {
                ForEach(shown) { line in
                    Rectangle()
                        .fill(line.area == nil ? Theme.track : line.color)
                        .opacity(hovered == nil || hovered == line.id ? 1 : 0.4)
                        .frame(width: max(3, usable * CGFloat(line.minutes) / CGFloat(max(1, week.total))))
                        .onHover { inside in hovered = inside ? line.id : (hovered == line.id ? nil : hovered) }
                        .help("\(line.title): \(FocusAreaBreakdown.text(line.minutes))")
                }
            }
        }
        .frame(height: 14)
        .clipShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown.map { "\($0.title) \(FocusAreaBreakdown.text($0.minutes))" }.joined(separator: ", "))
    }

    private func row(_ line: FocusAreaBreakdown.Line, week: FocusAreaBreakdown.Week) -> some View {
        let share = week.total > 0 ? Int((Double(line.minutes) / Double(week.total) * 100).rounded()) : 0
        return HStack(spacing: 10) {
            SymbolBadge(symbol: line.symbol, color: line.color, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(line.title)
                    .font(.callout.weight(.medium))
                Text(line.blocks == 1 ? "1 block" : "\(line.blocks) blocks")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if prefs.compare {
                let diff = line.minutes - line.before
                HStack(spacing: 3) {
                    if diff != 0 {
                        Image(systemName: diff > 0 ? "arrow.up" : "arrow.down")
                    }
                    Text(FocusAreaBreakdown.change(diff))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .help("Same days of the week before: \(FocusAreaBreakdown.text(line.before))")
            }
            Text(FocusAreaBreakdown.text(line.minutes))
                .font(.stat(14))
                .frame(minWidth: 56, alignment: .trailing)
            Text("\(share)%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .opacity(hovered == nil || hovered == line.id ? 1 : 0.55)
        .onHover { inside in hovered = inside ? line.id : (hovered == line.id ? nil : hovered) }
        .accessibilityElement(children: .combine)
    }

    private func untagged(_ week: FocusAreaBreakdown.Week) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(spacing: 8) {
                Label(untaggedTitle(week.untagged.count), systemImage: "tag")
                    .font(.callout.weight(.medium))
                Spacer(minLength: 8)
                Menu("Give them all an area") {
                    ForEach(LifeArea.allCases) { area in
                        Button {
                            setArea(area, for: week.untagged.map(\.id))
                        } label: {
                            Label(area.title, systemImage: area.symbol)
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .controlSize(.small)
            }
            ForEach(week.untagged.prefix(6)) { session in
                HStack(spacing: 10) {
                    Text(session.start.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(width: 92, alignment: .leading)
                    Text(session.label.isEmpty ? "Focus" : session.label)
                        .font(.callout)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text("\(session.minutes) min")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Menu("Area") {
                        ForEach(LifeArea.allCases) { area in
                            Button {
                                setArea(area, for: [session.id])
                            } label: {
                                Label(area.title, systemImage: area.symbol)
                            }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .controlSize(.small)
                    .help("Give this block an area")
                }
            }
            if week.untagged.count > 6 {
                Text("and \(week.untagged.count - 6) more")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func untaggedTitle(_ count: Int) -> String {
        count == 1 ? "1 block without an area" : "\(count) blocks without an area"
    }

    private func footer(_ week: FocusAreaBreakdown.Week) -> some View {
        DisclosureGroup(isExpanded: $showSettings) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Compare with the same days of the week before", isOn: $prefs.compare)
                Toggle("List blocks without an area so I can give them one", isOn: $prefs.showUntagged)
                Text("The area comes from the picker under \"What are you working on?\" on the timer. Kept on this Mac; nothing goes online.")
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

    private func setArea(_ area: LifeArea, for ids: [UUID]) {
        let wanted = Set(ids)
        for index in store.data.focus.indices where wanted.contains(store.data.focus[index].id) {
            store.data.focus[index].area = area
        }
    }
}

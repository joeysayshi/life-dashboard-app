import SwiftUI

/// Focus by area in the weekly review (22 Nov): a row on the Review screen's "Your week" card
/// (under the focus goal row) showing where the week's focus time went, split by life area
/// (Work, Health, Mind…): a stacked colour bar and a chip per area with its time, share and the
/// change against the same days of the week before. The same split goes into "Copy as text",
/// Save to Journal and what Joey reads about the week (get_week), so "where did my focus go
/// this week?" gets a real answer.
/// It reads the same blocks as the Focus screen's "Focus by area" panel (AppStore.data.focus by
/// FocusSession.area, plus the block running now under the area picked on the timer), but for
/// exactly the days the card counts (Monday to Sunday, up to today for this week).
/// Mac-only settings in UserDefaults (weeklyReview.focusAreas for the row, weeklyAsk.focusAreas
/// for Joey, both on by default); nothing goes online.
@MainActor
enum WeeklyFocusAreas {
    static let key = "weeklyReview.focusAreas"
    static let joeyKey = "weeklyAsk.focusAreas"

    /// Show the row on the "Your week" card.
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    /// Let Joey read the split when he looks at a week.
    static var joeyCanRead: Bool { UserDefaults.standard.object(forKey: joeyKey) as? Bool ?? true }

    /// One area's share of the week (area nil = blocks without one).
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

    struct Split {
        var lines: [Line]
        var total: Int
        var totalBefore: Int
        /// Minutes of the block running now (already counted under its area).
        var running: Int
        /// The biggest area that has one, or nil when no block has an area.
        var top: Line? { lines.first { $0.area != nil && $0.minutes > 0 } }
        var untaggedMinutes: Int { lines.first { $0.area == nil }?.minutes ?? 0 }
        func share(_ line: Line) -> Int {
            total > 0 ? Int((Double(line.minutes) / Double(total) * 100).rounded()) : 0
        }
    }

    /// Minutes and blocks per area key for the counted days of a week.
    private static func tally(_ week: WeekSummary) -> (minutes: [String: Int], blocks: [String: Int], running: Int) {
        let end = Day.adding(max(0, week.counted), to: week.start)
        var minutes: [String: Int] = [:]
        var blocks: [String: Int] = [:]
        for s in AppStore.shared.data.focus where s.start >= week.start && s.start < end {
            minutes[s.area?.rawValue ?? "none", default: 0] += s.minutes
            blocks[s.area?.rawValue ?? "none", default: 0] += 1
        }
        // The block running now counts for this week, under the area picked on the timer.
        var running = 0
        let timer = FocusTimer.shared
        if week.isCurrent, timer.isActive, timer.phase == .focus, timer.elapsedMinutes > 0 {
            running = timer.elapsedMinutes
            minutes[timer.area?.rawValue ?? "none", default: 0] += running
        }
        return (minutes, blocks, running)
    }

    /// The split for a week, compared with `before` (the same days of the week before).
    static func split(_ week: WeekSummary, before: WeekSummary?) -> Split {
        let now = tally(week)
        var then: [String: Int] = [:]
        if let before { then = tally(before).minutes }

        let areas: [LifeArea?] = LifeArea.allCases.map { Optional($0) } + [nil]
        let lines = areas.compactMap { area -> Line? in
            let key = area?.rawValue ?? "none"
            let m = now.minutes[key] ?? 0
            let b = then[key] ?? 0
            guard m > 0 || b > 0 else { return nil }
            return Line(area: area, minutes: m, blocks: now.blocks[key] ?? 0, before: b)
        }
        .sorted { a, b in
            // Biggest first; "No area" always last.
            if (a.area == nil) != (b.area == nil) { return b.area == nil }
            return a.minutes != b.minutes ? a.minutes > b.minutes : a.before > b.before
        }
        return Split(lines: lines,
                     total: lines.reduce(0) { $0 + $1.minutes },
                     totalBefore: lines.reduce(0) { $0 + $1.before },
                     running: now.running)
    }

    /// The area that grew or shrank the most against the week before, as a few words.
    static func biggestChange(_ split: Split) -> (text: String, up: Bool)? {
        guard split.totalBefore > 0 else { return nil }
        guard let line = split.lines.filter({ $0.area != nil })
            .max(by: { abs($0.minutes - $0.before) < abs($1.minutes - $1.before) }) else { return nil }
        let diff = line.minutes - line.before
        guard abs(diff) >= 15 else { return nil }
        return ("\(line.title) \(FocusAreaBreakdown.change(diff)) on last week", diff > 0)
    }

    /// One line for "Copy as text" and the Journal, e.g. "Focus by area: Work 3 h (62%), Mind 1 h (21%), No area 50 min".
    static func textLine(_ week: WeekSummary, before: WeekSummary?) -> String? {
        guard isOn else { return nil }
        let split = Self.split(week, before: before)
        guard split.total > 0 else { return nil }
        let parts = split.lines.filter { $0.minutes > 0 }.map {
            "\($0.title) \(FocusAreaBreakdown.text($0.minutes)) (\(split.share($0))%)"
        }
        return "Focus by area: " + parts.joined(separator: ", ")
    }

    /// The split for Joey (Views/WeeklyAsk.swift), whatever the row's switch says.
    static func joeyLine(_ week: WeekSummary, before: WeekSummary) -> String? {
        guard joeyCanRead else { return nil }
        let split = Self.split(week, before: before)
        guard split.total > 0 || split.totalBefore > 0 else { return nil }
        let parts = split.lines.map { line -> String in
            var details: [String] = []
            if split.total > 0 { details.append("\(split.share(line))%") }
            if line.blocks > 0 { details.append("\(line.blocks) \(line.blocks == 1 ? "block" : "blocks")") }
            if split.totalBefore > 0 {
                details.append("\(FocusAreaBreakdown.change(line.minutes - line.before)) on the same days of the week before")
            }
            let tail = details.isEmpty ? "" : " (" + details.joined(separator: ", ") + ")"
            return "\(line.title) \(FocusAreaBreakdown.text(line.minutes))" + tail
        }
        var result = "Focus by life area (where the focus time went, from the area picked on the timer for each block): " + parts.joined(separator: "; ") + "."
        if split.untaggedMinutes > 0 {
            result += " \"No area\" means blocks logged without an area; the user can give them one on the Focus screen's \"Focus by area\" panel."
        }
        if split.running > 0 { result += " Includes the block running now." }
        return result
    }
}

// MARK: - The row on the card

/// Where the week's focus went on the "Your week" card: a stacked bar and a chip per area.
struct WeeklyFocusAreasRow: View {
    var week: WeekSummary
    var before: WeekSummary
    @AppStorage(WeeklyFocusAreas.key) private var isOn = true
    /// Ticks every 20 s, so a running focus block moves the bar.
    @ObservedObject private var goal = FocusGoal.shared
    @ObservedObject private var store = AppStore.shared
    @State private var hovered: String? = nil

    var body: some View {
        let _ = goal.tick
        let split = WeeklyFocusAreas.split(week, before: before)
        if isOn, split.total > 0 {
            content(split)
        }
    }

    private func content(_ split: WeeklyFocusAreas.Split) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(split.top?.color ?? Theme.accent)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.secondary.opacity(0.1)))

                VStack(alignment: .leading, spacing: 3) {
                    headline(split)
                        .font(.body.weight(.semibold))
                    HStack(spacing: 4) {
                        if let change = WeeklyFocusAreas.biggestChange(split) {
                            Image(systemName: change.up ? "arrow.up.right" : "arrow.down.right")
                            Text(change.text)
                        } else {
                            Text(detail(split))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .monospacedDigit()
                }
                Spacer(minLength: 8)
            }

            stackedBar(split)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8, alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                ForEach(split.lines.filter { $0.minutes > 0 }) { line in
                    chip(line, split: split)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    private func headline(_ split: WeeklyFocusAreas.Split) -> Text {
        if let top = split.top {
            return Text("Focus by area: most went to ") + Text(top.title).foregroundColor(top.color)
                + Text(" (\(split.share(top))%)")
        }
        return Text("Focus by area: no blocks with an area yet")
    }

    private func detail(_ split: WeeklyFocusAreas.Split) -> String {
        let areas = split.lines.filter { $0.area != nil && $0.minutes > 0 }.count
        var parts = ["\(FocusAreaBreakdown.text(split.total)) of focus"]
        if areas > 0 { parts.append(areas == 1 ? "in 1 area" : "across \(areas) areas") }
        if split.untaggedMinutes > 0 { parts.append("\(FocusAreaBreakdown.text(split.untaggedMinutes)) without an area") }
        return parts.joined(separator: ", ")
    }

    private func stackedBar(_ split: WeeklyFocusAreas.Split) -> some View {
        let shown = split.lines.filter { $0.minutes > 0 }
        return GeometryReader { geo in
            let spacing: CGFloat = 2
            let usable = max(0, geo.size.width - spacing * CGFloat(max(0, shown.count - 1)))
            HStack(spacing: spacing) {
                ForEach(shown) { line in
                    Rectangle()
                        .fill(line.area == nil ? Theme.track : line.color)
                        .opacity(hovered == nil || hovered == line.id ? 1 : 0.4)
                        .frame(width: max(3, usable * CGFloat(line.minutes) / CGFloat(max(1, split.total))))
                        .onHover { inside in hovered = inside ? line.id : (hovered == line.id ? nil : hovered) }
                        .help("\(line.title): \(FocusAreaBreakdown.text(line.minutes))")
                }
            }
        }
        .frame(height: 10)
        .clipShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Focus by area: " + shown.map { "\($0.title) \(FocusAreaBreakdown.text($0.minutes))" }.joined(separator: ", "))
    }

    private func chip(_ line: WeeklyFocusAreas.Line, split: WeeklyFocusAreas.Split) -> some View {
        let diff = line.minutes - line.before
        return HStack(spacing: 6) {
            Image(systemName: line.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(line.color)
                .frame(width: 16)
            Text(line.title)
                .font(.callout.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(FocusAreaBreakdown.text(line.minutes))
                .font(.callout)
                .monospacedDigit()
            Text("\(split.share(line))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.secondary.opacity(hovered == line.id ? 0.16 : 0.08)))
        .onHover { inside in hovered = inside ? line.id : (hovered == line.id ? nil : hovered) }
        .help(chipHelp(line, diff: diff, hasBefore: split.totalBefore > 0))
        .accessibilityElement(children: .combine)
    }

    private func chipHelp(_ line: WeeklyFocusAreas.Line, diff: Int, hasBefore: Bool) -> String {
        var text = "\(line.title): \(FocusAreaBreakdown.text(line.minutes)) in \(line.blocks) \(line.blocks == 1 ? "block" : "blocks")"
        if hasBefore {
            text += diff == 0 ? ", same as the same days of the week before"
                              : ", \(FocusAreaBreakdown.change(diff)) on the same days of the week before (\(FocusAreaBreakdown.text(line.before)))"
        }
        if line.area == nil { text += ". Give these blocks an area on the Focus screen, \"Focus by area\"." }
        return text
    }
}

/// The switches for the row and for Joey, in the card's settings.
struct WeeklyFocusAreasSwitch: View {
    @AppStorage(WeeklyFocusAreas.key) private var isOn = true
    @AppStorage(WeeklyFocusAreas.joeyKey) private var joey = true

    var body: some View {
        HStack(spacing: 16) {
            Toggle("Show where focus went, by area", isOn: $isOn)
                .help("A colour bar and a chip per life area (Work, Health, Mind…) under the focus goal. Also adds a line to Copy as text and Save to Journal.")
            Toggle("Joey can see the area split", isOn: $joey)
                .help("When you ask Joey how your week went, he can say where the focus time went.")
        }
    }
}

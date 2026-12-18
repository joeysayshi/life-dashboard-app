import SwiftUI

/// Focus by area in the monthly review (22 Nov): a row on the Review screen's "Your month" card
/// (under the focus goal row) showing where the month's focus time went, split by life area
/// (Work, Health, Mind…): a stacked colour bar, a chip per area with its time, share and the
/// change against the same days of the month before, and a small "week by week" strip so you can
/// see how the mix moved through the month. The same split goes into "Copy as text",
/// Save to Journal and what Joey reads about the month (get_month), so "where did my focus go
/// this month?" gets a real answer.
/// It reads the same blocks as the weekly row (Views/WeeklyFocusAreas.swift) and the Focus
/// screen's "Focus by area" panel: AppStore.data.focus by FocusSession.area, plus the block running
/// now under the area picked on the timer, for exactly the days the card counts (the 1st up to
/// today for this month).
/// Mac-only settings in UserDefaults (monthlyReview.focusAreas for the row, monthlyAsk.focusAreas
/// for Joey, both on by default); nothing goes online.
@MainActor
enum MonthlyFocusAreas {
    static let key = "monthlyReview.focusAreas"
    static let joeyKey = "monthlyAsk.focusAreas"

    /// Show the row on the "Your month" card.
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    /// Let Joey read the split when he looks at a month.
    static var joeyCanRead: Bool { UserDefaults.standard.object(forKey: joeyKey) as? Bool ?? true }

    /// One area's share of the month (area nil = blocks without one).
    struct Line: Identifiable {
        var area: LifeArea?
        var minutes: Int
        var blocks: Int
        var before: Int
        /// Minutes in each Monday-to-Sunday week of the month (same order as MonthSummary.weeks).
        var byWeek: [Int]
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
        /// The month's weeks, as day positions (MonthSummary.weeks).
        var weeks: [Range<Int>]
        /// The biggest area that has one, or nil when no block has an area.
        var top: Line? { lines.first { $0.area != nil && $0.minutes > 0 } }
        var untaggedMinutes: Int { lines.first { $0.area == nil }?.minutes ?? 0 }
        func share(_ line: Line) -> Int {
            total > 0 ? Int((Double(line.minutes) / Double(total) * 100).rounded()) : 0
        }
        /// All areas' minutes in week `index`.
        func weekTotal(_ index: Int) -> Int { lines.reduce(0) { $0 + ($1.byWeek.indices.contains(index) ? $1.byWeek[index] : 0) } }
    }

    private struct Tally {
        var minutes: [String: Int] = [:]
        var blocks: [String: Int] = [:]
        var byWeek: [String: [Int]] = [:]
        var running = 0
    }

    /// Minutes, blocks and minutes per week for each area key, for the counted days of a month.
    private static func tally(_ month: MonthSummary) -> Tally {
        var t = Tally()
        let counted = max(0, min(month.counted, month.days.count))
        guard counted > 0 else { return t }
        let end = Day.adding(counted, to: month.start)
        let weeks = month.weeks
        // Which week each counted day falls in.
        var weekOfDay = [Int](repeating: 0, count: counted)
        for (w, range) in weeks.enumerated() {
            for i in range where i < counted { weekOfDay[i] = w }
        }
        func add(_ key: String, _ minutes: Int, dayIndex: Int) {
            t.minutes[key, default: 0] += minutes
            var row = t.byWeek[key] ?? [Int](repeating: 0, count: weeks.count)
            let w = weekOfDay.indices.contains(dayIndex) ? weekOfDay[dayIndex] : 0
            if row.indices.contains(w) { row[w] += minutes }
            t.byWeek[key] = row
        }
        for s in AppStore.shared.data.focus where s.start >= month.start && s.start < end {
            let key = s.area?.rawValue ?? "none"
            let index = Calendar.current.dateComponents([.day], from: month.start, to: Day.start(s.start)).day ?? 0
            add(key, s.minutes, dayIndex: index)
            t.blocks[key, default: 0] += 1
        }
        // The block running now counts for this month, under the area picked on the timer.
        let timer = FocusTimer.shared
        if month.isCurrent, timer.isActive, timer.phase == .focus, timer.elapsedMinutes > 0 {
            t.running = timer.elapsedMinutes
            add(timer.area?.rawValue ?? "none", t.running, dayIndex: counted - 1)
        }
        return t
    }

    /// The split for a month, compared with `before` (the same days of the month before).
    static func split(_ month: MonthSummary, before: MonthSummary?) -> Split {
        let now = tally(month)
        var then: [String: Int] = [:]
        if let before { then = tally(before).minutes }
        let weeks = month.weeks

        let areas: [LifeArea?] = LifeArea.allCases.map { Optional($0) } + [nil]
        let lines = areas.compactMap { area -> Line? in
            let key = area?.rawValue ?? "none"
            let m = now.minutes[key] ?? 0
            let b = then[key] ?? 0
            guard m > 0 || b > 0 else { return nil }
            return Line(area: area, minutes: m, blocks: now.blocks[key] ?? 0, before: b,
                        byWeek: now.byWeek[key] ?? [Int](repeating: 0, count: weeks.count))
        }
        .sorted { a, b in
            // Biggest first; "No area" always last.
            if (a.area == nil) != (b.area == nil) { return b.area == nil }
            return a.minutes != b.minutes ? a.minutes > b.minutes : a.before > b.before
        }
        return Split(lines: lines,
                     total: lines.reduce(0) { $0 + $1.minutes },
                     totalBefore: lines.reduce(0) { $0 + $1.before },
                     running: now.running,
                     weeks: weeks)
    }

    /// The area that grew or shrank the most against the month before, as a few words.
    static func biggestChange(_ split: Split) -> (text: String, up: Bool)? {
        guard split.totalBefore > 0 else { return nil }
        guard let line = split.lines.filter({ $0.area != nil })
            .max(by: { abs($0.minutes - $0.before) < abs($1.minutes - $1.before) }) else { return nil }
        let diff = line.minutes - line.before
        guard abs(diff) >= 30 else { return nil }
        return ("\(line.title) \(FocusAreaBreakdown.change(diff)) on last month", diff > 0)
    }

    /// One line for "Copy as text" and the Journal, e.g. "Focus by area: Work 12 h (58%), Mind 5 h (24%), No area 2 h".
    static func textLine(_ month: MonthSummary) -> String? {
        guard isOn else { return nil }
        let split = Self.split(month, before: nil)
        guard split.total > 0 else { return nil }
        let parts = split.lines.filter { $0.minutes > 0 }.map {
            "\($0.title) \(FocusAreaBreakdown.text($0.minutes)) (\(split.share($0))%)"
        }
        return "Focus by area: " + parts.joined(separator: ", ")
    }

    /// The split for Joey (MonthlyReview.report, get_month), whatever the row's switch says.
    static func joeyLine(_ month: MonthSummary, before: MonthSummary) -> String? {
        guard joeyCanRead else { return nil }
        let split = Self.split(month, before: before)
        guard split.total > 0 || split.totalBefore > 0 else { return nil }
        let parts = split.lines.map { line -> String in
            var details: [String] = []
            if split.total > 0 { details.append("\(split.share(line))%") }
            if line.blocks > 0 { details.append("\(line.blocks) \(line.blocks == 1 ? "block" : "blocks")") }
            if split.totalBefore > 0 {
                details.append("\(FocusAreaBreakdown.change(line.minutes - line.before)) on the same days of the month before")
            }
            let tail = details.isEmpty ? "" : " (" + details.joined(separator: ", ") + ")"
            return "\(line.title) \(FocusAreaBreakdown.text(line.minutes))" + tail
        }
        var result = "Focus by life area this month (where the focus time went, from the area picked on the timer for each block): " + parts.joined(separator: "; ") + "."
        if split.weeks.count >= 2, split.total > 0 {
            let weeks = split.weeks.enumerated().map { pair -> String in
                let w = pair.offset
                let range = pair.element
                let each = split.lines.filter { $0.byWeek.indices.contains(w) && $0.byWeek[w] > 0 }
                    .map { "\($0.title) \(FocusAreaBreakdown.text($0.byWeek[w]))" }
                return "\(month.weekText(range)): " + (each.isEmpty ? "no focus" : each.joined(separator: ", "))
            }
            result += " Areas week by week: " + weeks.joined(separator: "; ") + "."
        }
        if split.untaggedMinutes > 0 {
            result += " \"No area\" means blocks logged without an area; the user can give them one on the Focus screen's \"Focus by area\" panel."
        }
        if split.running > 0 { result += " Includes the block running now." }
        return result
    }
}

// MARK: - The row on the card

/// Where the month's focus went on the "Your month" card: a stacked bar, a chip per area and
/// the mix week by week.
struct MonthlyFocusAreasRow: View {
    var month: MonthSummary
    var before: MonthSummary
    @AppStorage(MonthlyFocusAreas.key) private var isOn = true
    /// Ticks every 20 s, so a running focus block moves the bar.
    @ObservedObject private var goal = FocusGoal.shared
    @ObservedObject private var store = AppStore.shared
    @State private var hovered: String? = nil

    var body: some View {
        let _ = goal.tick
        let split = MonthlyFocusAreas.split(month, before: before)
        if isOn, split.total > 0 {
            content(split)
        }
    }

    private func content(_ split: MonthlyFocusAreas.Split) -> some View {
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
                        if let change = MonthlyFocusAreas.biggestChange(split) {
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

            stackedBar(split.lines.filter { $0.minutes > 0 }, total: split.total, height: 10)
                .accessibilityLabel("Focus by area this month: " + split.lines.filter { $0.minutes > 0 }
                    .map { "\($0.title) \(FocusAreaBreakdown.text($0.minutes))" }.joined(separator: ", "))

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8, alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                ForEach(split.lines.filter { $0.minutes > 0 }) { line in
                    chip(line, split: split)
                }
            }

            if split.weeks.count >= 2 {
                weekByWeek(split)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    private func headline(_ split: MonthlyFocusAreas.Split) -> Text {
        if let top = split.top {
            return Text("Focus by area: most went to ") + Text(top.title).foregroundColor(top.color)
                + Text(" (\(split.share(top))%)")
        }
        return Text("Focus by area: no blocks with an area yet")
    }

    private func detail(_ split: MonthlyFocusAreas.Split) -> String {
        let areas = split.lines.filter { $0.area != nil && $0.minutes > 0 }.count
        var parts = ["\(FocusAreaBreakdown.text(split.total)) of focus"]
        if areas > 0 { parts.append(areas == 1 ? "in 1 area" : "across \(areas) areas") }
        if split.untaggedMinutes > 0 { parts.append("\(FocusAreaBreakdown.text(split.untaggedMinutes)) without an area") }
        return parts.joined(separator: ", ")
    }

    /// A capsule split into one coloured part per area, sized by minutes.
    private func stackedBar(_ shown: [MonthlyFocusAreas.Line], total: Int, height: CGFloat,
                            minutesOf: @escaping (MonthlyFocusAreas.Line) -> Int = { $0.minutes }) -> some View {
        GeometryReader { geo in
            let spacing: CGFloat = 2
            let usable = max(0, geo.size.width - spacing * CGFloat(max(0, shown.count - 1)))
            HStack(spacing: spacing) {
                ForEach(shown) { line in
                    Rectangle()
                        .fill(line.area == nil ? Theme.track : line.color)
                        .opacity(hovered == nil || hovered == line.id ? 1 : 0.4)
                        .frame(width: max(3, usable * CGFloat(minutesOf(line)) / CGFloat(max(1, total))))
                        .onHover { inside in hovered = inside ? line.id : (hovered == line.id ? nil : hovered) }
                        .help("\(line.title): \(FocusAreaBreakdown.text(minutesOf(line)))")
                }
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .accessibilityElement(children: .ignore)
    }

    /// One thin bar per week of the month, scaled to the busiest week, so the mix's drift shows.
    private func weekByWeek(_ split: MonthlyFocusAreas.Split) -> some View {
        let busiest = max(1, split.weeks.indices.map { split.weekTotal($0) }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 5) {
            Text("WEEK BY WEEK")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(Array(split.weeks.enumerated()), id: \.offset) { pair in
                weekRow(split, week: pair.offset, range: pair.element, busiest: busiest)
            }
        }
        .padding(.top, 2)
    }

    /// One week's line: its dates, a bar sized against the busiest week, and its total.
    private func weekRow(_ split: MonthlyFocusAreas.Split, week w: Int, range: Range<Int>, busiest: Int) -> some View {
        let total = split.weekTotal(w)
        let shown = split.lines.filter { $0.byWeek.indices.contains(w) && $0.byWeek[w] > 0 }
        let label = month.weekText(range)
        let width = CGFloat(total) / CGFloat(max(1, busiest))
        return HStack(spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 78, alignment: .leading)
            GeometryReader { geo in
                HStack(spacing: 0) {
                    if total > 0 {
                        stackedBar(shown, total: total, height: 6, minutesOf: { $0.byWeek[w] })
                            .frame(width: max(6, geo.size.width * width))
                    } else {
                        Capsule().fill(Theme.track).frame(width: 6, height: 6)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: geo.size.height)
            }
            .frame(height: 8)
            Text(total > 0 ? FocusAreaBreakdown.text(total) : "–")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 54, alignment: .trailing)
        }
        .help(weekHelp(label, shown: shown, week: w))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(weekHelp(label, shown: shown, week: w))
    }

    private func weekHelp(_ label: String, shown: [MonthlyFocusAreas.Line], week w: Int) -> String {
        guard !shown.isEmpty else { return "\(label): no focus" }
        return "\(label): " + shown.map { "\($0.title) \(FocusAreaBreakdown.text($0.byWeek[w]))" }.joined(separator: ", ")
    }

    private func chip(_ line: MonthlyFocusAreas.Line, split: MonthlyFocusAreas.Split) -> some View {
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

    private func chipHelp(_ line: MonthlyFocusAreas.Line, diff: Int, hasBefore: Bool) -> String {
        var text = "\(line.title): \(FocusAreaBreakdown.text(line.minutes)) in \(line.blocks) \(line.blocks == 1 ? "block" : "blocks")"
        if hasBefore {
            text += diff == 0 ? ", same as the same days of the month before"
                              : ", \(FocusAreaBreakdown.change(diff)) on the same days of the month before (\(FocusAreaBreakdown.text(line.before)))"
        }
        if line.area == nil { text += ". Give these blocks an area on the Focus screen, \"Focus by area\"." }
        return text
    }
}

/// The switches for the row and for Joey, on the "Your month" card under the focus goal switch.
struct MonthlyFocusAreasSwitch: View {
    @AppStorage(MonthlyFocusAreas.key) private var isOn = true
    @AppStorage(MonthlyFocusAreas.joeyKey) private var joey = true

    var body: some View {
        HStack(spacing: 16) {
            Toggle("Show where focus went, by area", isOn: $isOn)
                .help("A colour bar, a chip per life area (Work, Health, Mind…) and the mix week by week, under the focus goal. Also adds a line to Copy as text and Save to Journal.")
            Toggle("Joey can see the area split", isOn: $joey)
                .help("When you ask Joey how your month went, he can say where the focus time went, and how it moved week by week.")
        }
        .font(.callout)
    }
}

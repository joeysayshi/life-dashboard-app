import SwiftUI

/// Focus by area in the yearly review (22 Nov): a row on the Review screen's "Your year" card
/// (under "Months side by side") showing where the year's focus time went, split by life area
/// (Work, Health, Mind…): a stacked colour bar, a chip per area with its time, share and the change
/// against the same days of last year, and a "Month by month" chart with one little stacked column
/// per month, so you can see how the mix moved through the year. The same split goes into
/// "Copy as text", Save to Journal and what Joey reads about the year (get_year), so
/// "where did my focus go this year?" gets a real answer.
/// It adds up the monthly split (Views/MonthlyFocusAreas.swift) for each month of the year, so the
/// numbers match the "Your month" card exactly (the block running now counts, under the area
/// picked on the timer).
/// Mac-only settings in UserDefaults (yearlyReview.focusAreas for the row, yearlyAsk.focusAreas
/// for Joey, both on by default); nothing goes online.
@MainActor
enum YearlyFocusAreas {
    static let key = "yearlyReview.focusAreas"
    static let joeyKey = "yearlyAsk.focusAreas"

    /// Show the row on the "Your year" card.
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    /// Let Joey read the split when he looks at a year.
    static var joeyCanRead: Bool { UserDefaults.standard.object(forKey: joeyKey) as? Bool ?? true }

    /// One area's share of the year (area nil = blocks without one).
    struct Line: Identifiable {
        var area: LifeArea?
        var minutes: Int
        var blocks: Int
        var before: Int
        /// Minutes in each month of the year that has started (same order as YearSummary.months).
        var byMonth: [Int]
        var id: String { area?.rawValue ?? "none" }
        var title: String { area?.title ?? "No area" }
        var symbol: String { area?.symbol ?? "questionmark.circle" }
        var color: Color { area?.color ?? Color.secondary }
    }

    struct Split {
        var lines: [Line]
        var total: Int
        var totalBefore: Int
        var running: Int
        /// The year's started months.
        var months: [MonthSummary]
        var top: Line? { lines.first { $0.area != nil && $0.minutes > 0 } }
        var untaggedMinutes: Int { lines.first { $0.area == nil }?.minutes ?? 0 }
        func share(_ line: Line) -> Int {
            total > 0 ? Int((Double(line.minutes) / Double(total) * 100).rounded()) : 0
        }
        /// All areas' minutes in month `index`.
        func monthTotal(_ index: Int) -> Int {
            lines.reduce(0) { $0 + ($1.byMonth.indices.contains(index) ? $1.byMonth[index] : 0) }
        }
        /// The area with the most time in month `index`, if any block there has an area.
        func topArea(inMonth index: Int) -> Line? {
            lines.filter { $0.area != nil && $0.byMonth.indices.contains(index) && $0.byMonth[index] > 0 }
                .max { $0.byMonth[index] < $1.byMonth[index] }
        }
    }

    /// The split for a year, compared with `before` (the same days of the year before).
    static func split(_ year: YearSummary, before: YearSummary?) -> Split {
        let count = year.months.count
        var minutes: [String: Int] = [:]
        var blocks: [String: Int] = [:]
        var byMonth: [String: [Int]] = [:]
        var running = 0
        for (i, month) in year.months.enumerated() {
            let m = MonthlyFocusAreas.split(month, before: nil)
            running += m.running
            for line in m.lines where line.minutes > 0 || line.blocks > 0 {
                minutes[line.id, default: 0] += line.minutes
                blocks[line.id, default: 0] += line.blocks
                var row = byMonth[line.id] ?? [Int](repeating: 0, count: count)
                row[i] += line.minutes
                byMonth[line.id] = row
            }
        }
        var then: [String: Int] = [:]
        if let before {
            for month in before.months {
                for line in MonthlyFocusAreas.split(month, before: nil).lines {
                    then[line.id, default: 0] += line.minutes
                }
            }
        }
        let areas: [LifeArea?] = LifeArea.allCases.map { Optional($0) } + [nil]
        let lines = areas.compactMap { area -> Line? in
            let key = area?.rawValue ?? "none"
            let m = minutes[key] ?? 0
            let b = then[key] ?? 0
            guard m > 0 || b > 0 else { return nil }
            return Line(area: area, minutes: m, blocks: blocks[key] ?? 0, before: b,
                        byMonth: byMonth[key] ?? [Int](repeating: 0, count: count))
        }
        .sorted { a, b in
            // Biggest first; "No area" always last.
            if (a.area == nil) != (b.area == nil) { return b.area == nil }
            return a.minutes != b.minutes ? a.minutes > b.minutes : a.before > b.before
        }
        return Split(lines: lines,
                     total: lines.reduce(0) { $0 + $1.minutes },
                     totalBefore: lines.reduce(0) { $0 + $1.before },
                     running: running,
                     months: year.months)
    }

    /// The area that grew or shrank the most against last year, as a few words.
    static func biggestChange(_ split: Split) -> (text: String, up: Bool)? {
        guard split.totalBefore > 0 else { return nil }
        guard let line = split.lines.filter({ $0.area != nil })
            .max(by: { abs($0.minutes - $0.before) < abs($1.minutes - $1.before) }) else { return nil }
        let diff = line.minutes - line.before
        guard abs(diff) >= 60 else { return nil }
        return ("\(line.title) \(FocusAreaBreakdown.change(diff)) on last year", diff > 0)
    }

    /// One line for "Copy as text" and the Journal, e.g. "Focus by area: Work 120 h (58%), Mind 50 h (24%)".
    static func textLine(_ year: YearSummary) -> String? {
        guard isOn else { return nil }
        let split = Self.split(year, before: nil)
        guard split.total > 0 else { return nil }
        let parts = split.lines.filter { $0.minutes > 0 }.map {
            "\($0.title) \(FocusAreaBreakdown.text($0.minutes)) (\(split.share($0))%)"
        }
        return "Focus by area: " + parts.joined(separator: ", ")
    }

    /// The split for Joey (YearlyAsk.report, get_year), whatever the row's switch says.
    static func joeyLine(_ year: YearSummary, before: YearSummary) -> String? {
        guard joeyCanRead else { return nil }
        let split = Self.split(year, before: before)
        guard split.total > 0 || split.totalBefore > 0 else { return nil }
        let parts = split.lines.map { line -> String in
            var details: [String] = []
            if split.total > 0 { details.append("\(split.share(line))%") }
            if line.blocks > 0 { details.append("\(line.blocks) \(line.blocks == 1 ? "block" : "blocks")") }
            if split.totalBefore > 0 {
                details.append("\(FocusAreaBreakdown.change(line.minutes - line.before)) on the same days of the year before")
            }
            let tail = details.isEmpty ? "" : " (" + details.joined(separator: ", ") + ")"
            return "\(line.title) \(FocusAreaBreakdown.text(line.minutes))" + tail
        }
        var result = "Focus by life area this year (where the focus time went, from the area picked on the timer for each block): " + parts.joined(separator: "; ") + "."
        if split.months.count >= 2, split.total > 0 {
            let months = split.months.enumerated().map { pair -> String in
                let i = pair.offset
                let each = split.lines.filter { $0.byMonth.indices.contains(i) && $0.byMonth[i] > 0 }
                    .map { "\($0.title) \(FocusAreaBreakdown.text($0.byMonth[i]))" }
                return "\(MonthlyReview.shortName(pair.element.start)): " + (each.isEmpty ? "no focus" : each.joined(separator: ", "))
            }
            result += " Areas month by month: " + months.joined(separator: "; ") + "."
        }
        if split.untaggedMinutes > 0 {
            result += " \"No area\" means blocks logged without an area; the user can give them one on the Focus screen's \"Focus by area\" panel."
        }
        if split.running > 0 { result += " Includes the block running now." }
        return result
    }
}

// MARK: - The row on the card

/// Where the year's focus went on the "Your year" card: a stacked bar, a chip per area and a
/// little stacked column per month.
struct YearlyFocusAreasRow: View {
    var year: YearSummary
    var before: YearSummary
    @AppStorage(YearlyFocusAreas.key) private var isOn = true
    /// Ticks every 20 s, so a running focus block moves the bar.
    @ObservedObject private var goal = FocusGoal.shared
    @ObservedObject private var store = AppStore.shared
    @State private var hovered: String? = nil

    var body: some View {
        let _ = goal.tick
        let split = YearlyFocusAreas.split(year, before: before)
        if isOn, split.total > 0 {
            content(split)
        }
    }

    private func content(_ split: YearlyFocusAreas.Split) -> some View {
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
                        if let change = YearlyFocusAreas.biggestChange(split) {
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

            stackedBar(split.lines.filter { $0.minutes > 0 }, total: split.total)
                .accessibilityLabel("Focus by area this year: " + split.lines.filter { $0.minutes > 0 }
                    .map { "\($0.title) \(FocusAreaBreakdown.text($0.minutes))" }.joined(separator: ", "))

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8, alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                ForEach(split.lines.filter { $0.minutes > 0 }) { line in
                    chip(line, split: split)
                }
            }

            if split.months.count >= 2 {
                monthByMonth(split)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    private func headline(_ split: YearlyFocusAreas.Split) -> Text {
        if let top = split.top {
            return Text("Focus by area: most went to ") + Text(top.title).foregroundColor(top.color)
                + Text(" (\(split.share(top))%)")
        }
        return Text("Focus by area: no blocks with an area yet")
    }

    private func detail(_ split: YearlyFocusAreas.Split) -> String {
        let areas = split.lines.filter { $0.area != nil && $0.minutes > 0 }.count
        var parts = ["\(FocusAreaBreakdown.text(split.total)) of focus"]
        if areas > 0 { parts.append(areas == 1 ? "in 1 area" : "across \(areas) areas") }
        if split.untaggedMinutes > 0 { parts.append("\(FocusAreaBreakdown.text(split.untaggedMinutes)) without an area") }
        return parts.joined(separator: ", ")
    }

    /// A capsule split into one coloured part per area, sized by minutes.
    private func stackedBar(_ shown: [YearlyFocusAreas.Line], total: Int) -> some View {
        GeometryReader { geo in
            let spacing: CGFloat = 2
            let usable = max(0, geo.size.width - spacing * CGFloat(max(0, shown.count - 1)))
            HStack(spacing: spacing) {
                ForEach(shown) { line in
                    Rectangle()
                        .fill(line.area == nil ? Theme.track : line.color)
                        .opacity(hovered == nil || hovered == line.id ? 1 : 0.4)
                        .frame(width: max(3, usable * CGFloat(line.minutes) / CGFloat(max(1, total))))
                        .onHover { inside in hovered = inside ? line.id : (hovered == line.id ? nil : hovered) }
                        .help("\(line.title): \(FocusAreaBreakdown.text(line.minutes))")
                }
            }
        }
        .frame(height: 10)
        .clipShape(Capsule())
        .accessibilityElement(children: .ignore)
    }

    /// Twelve little columns, January to December: each a stack of the month's areas, as minutes a
    /// day so a month still going compares fairly, scaled to the busiest month.
    private func monthByMonth(_ split: YearlyFocusAreas.Split) -> some View {
        let perDay: [Double] = split.months.indices.map {
            Double(split.monthTotal($0)) / Double(max(1, split.months[$0].counted))
        }
        let busiest = max(1, perDay.max() ?? 1)
        let height: CGFloat = 54
        return VStack(alignment: .leading, spacing: 5) {
            Text("MONTH BY MONTH, PER DAY")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(0..<12, id: \.self) { i in
                    VStack(spacing: 4) {
                        column(split, index: i, perDay: perDay, busiest: busiest, height: height)
                            .frame(height: height, alignment: .bottom)
                        Text(monthLetter(i))
                            .font(.caption2)
                            .foregroundStyle(split.months.indices.contains(i) ? Color.secondary : Color.secondary.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.top, 2)
    }

    private func column(_ split: YearlyFocusAreas.Split, index i: Int, perDay: [Double], busiest: Double, height: CGFloat) -> some View {
        let started = split.months.indices.contains(i)
        let total = started ? split.monthTotal(i) : 0
        let shown = started ? split.lines.filter { $0.byMonth.indices.contains(i) && $0.byMonth[i] > 0 } : []
        let full = started ? height * CGFloat(perDay[i] / busiest) : 0
        let help = monthHelp(split, index: i, shown: shown, total: total)
        return VStack(spacing: 1) {
            Spacer(minLength: 0)
            if total > 0 {
                // Biggest area at the bottom of the column.
                ForEach(Array(shown.reversed())) { line in
                    Rectangle()
                        .fill(line.area == nil ? Theme.track : line.color)
                        .opacity(hovered == nil || hovered == line.id ? 1 : 0.4)
                        .frame(height: max(1.5, (full - CGFloat(max(0, shown.count - 1))) * CGFloat(line.byMonth[i]) / CGFloat(total)))
                }
            } else {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Theme.track.opacity(started ? 1 : 0.5))
                    .frame(height: 3)
            }
        }
        .frame(maxWidth: 22)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .contentShape(Rectangle())
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(help)
    }

    private func monthLetter(_ i: Int) -> String {
        let start = Calendar.current.date(byAdding: .month, value: i, to: year.start) ?? year.start
        return String(MonthlyReview.shortName(start).prefix(1))
    }

    private func monthHelp(_ split: YearlyFocusAreas.Split, index i: Int, shown: [YearlyFocusAreas.Line], total: Int) -> String {
        let start = Calendar.current.date(byAdding: .month, value: i, to: year.start) ?? year.start
        let name = start.formatted(.dateTime.month(.wide))
        guard split.months.indices.contains(i) else { return "\(name): still to come" }
        guard total > 0 else { return "\(name): no focus" }
        let perDay = total / max(1, split.months[i].counted)
        return "\(name): \(FocusAreaBreakdown.text(total)) (\(FocusAreaBreakdown.text(perDay)) a day). "
            + shown.map { "\($0.title) \(FocusAreaBreakdown.text($0.byMonth[i]))" }.joined(separator: ", ")
    }

    private func chip(_ line: YearlyFocusAreas.Line, split: YearlyFocusAreas.Split) -> some View {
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
        .help(chipHelp(line, split: split, diff: diff))
        .accessibilityElement(children: .combine)
    }

    private func chipHelp(_ line: YearlyFocusAreas.Line, split: YearlyFocusAreas.Split, diff: Int) -> String {
        var text = "\(line.title): \(FocusAreaBreakdown.text(line.minutes)) in \(line.blocks) \(line.blocks == 1 ? "block" : "blocks")"
        if split.totalBefore > 0 {
            text += diff == 0 ? ", same as the same days of last year"
                              : ", \(FocusAreaBreakdown.change(diff)) on the same days of last year (\(FocusAreaBreakdown.text(line.before)))"
        }
        if let best = line.byMonth.indices.max(by: { line.byMonth[$0] < line.byMonth[$1] }), line.byMonth[best] > 0,
           split.months.indices.contains(best) {
            text += ". Most in \(split.months[best].start.formatted(.dateTime.month(.wide))) (\(FocusAreaBreakdown.text(line.byMonth[best])))"
        }
        if line.area == nil { text += ". Give these blocks an area on the Focus screen, \"Focus by area\"." }
        return text
    }
}

/// The switches for the row and for Joey, in the "Your year" card's settings.
struct YearlyFocusAreasSwitch: View {
    @AppStorage(YearlyFocusAreas.key) private var isOn = true
    @AppStorage(YearlyFocusAreas.joeyKey) private var joey = true

    var body: some View {
        HStack(spacing: 16) {
            Toggle("Show where focus went, by area", isOn: $isOn)
                .help("A colour bar, a chip per life area (Work, Health, Mind…) and a column per month, under Months side by side. Also adds a line to Copy as text and Save to Journal.")
            Toggle("Joey can see the area split", isOn: $joey)
                .help("When you ask Joey how your year went, he can say where the focus time went, and how it moved month by month.")
        }
        .font(.callout)
    }
}

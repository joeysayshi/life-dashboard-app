import SwiftUI

// MARK: - Joey draws his own screens (12 Dec)

/// "The AI makes the UI": instead of sending you off to Google or a website, Joey lays out what
/// he found on his own screen in full-screen Joey: a title, then cards built from a few kinds of
/// block (stats, a comparison, a list, steps, a table, a bar chart, a timeline, a note, links).
/// His core moves down to the bottom-right corner while it's up, like the map
/// (Views/Joey/JarvisStage.swift). Esc, Close or "close that" puts it away; Back shows the one
/// before (the last 10 are kept in memory).
///
/// It's Joey's draw_screen tool, given to him while UserDefaults jarvis.drawScreens is on (on;
/// Settings, Joey, "Full-screen Joey look"). In full-screen Joey he's told to use it for any
/// answer with more than a couple of facts (search results, prices, comparisons, how-tos,
/// schedules) rather than opening a site in Chrome; elsewhere only when you ask him to show
/// something (it then opens full-screen Joey). Drawing only: nothing is fetched to draw it, and
/// a link opens in the browser only when you click it. Nothing while Tap In is Away. Everything
/// on it is what Joey wrote in that answer (from your data or his web search), so the spec rule
/// "never invent readings" is up to him, as with his spoken answers.
enum JarvisCardsSettings {
    nonisolated static let key = "jarvis.drawScreens"
    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// One screen Joey drew.
struct JarvisCard: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var subtitle: String
    var blocks: [Block]

    struct Stat: Equatable { var label: String; var value: String; var note: String }
    struct Bar: Equatable { var label: String; var value: Double }
    struct Column: Equatable { var name: String; var lines: [String] }
    struct Event: Equatable { var when: String; var what: String }
    struct Link: Equatable { var title: String; var url: String }

    enum Kind: Equatable {
        case text(String)
        case bullets([String])
        case steps([String])
        case stats([Stat])
        case table(columns: [String], rows: [[String]])
        case bars(unit: String, [Bar])
        case compare([Column])
        case timeline([Event])
        case note(String)
        case links([Link])
    }

    struct Block: Identifiable, Equatable {
        let id = UUID()
        var heading: String
        var kind: Kind
        /// Wide blocks (tables, comparisons, charts) take the whole row.
        var wide: Bool {
            switch kind {
            case .table, .compare, .bars, .timeline: return true
            default: return false
            }
        }
    }
}

@MainActor
final class JarvisCards: ObservableObject {
    static let shared = JarvisCards()

    @Published private(set) var shown: JarvisCard?
    private var history: [JarvisCard] = []
    var canGoBack: Bool { !history.isEmpty }

    nonisolated static let toolName = "draw_screen"

    /// The tool, with every kind of block it can draw.
    nonisolated static func toolDefinition() -> [String: Any] {
        let strings: [String: Any] = ["type": "array", "items": ["type": "string"]]
        let block: [String: Any] = [
            "type": "object",
            "properties": [
                "type": ClaudeAPI.choice("The kind of block", ["text", "bullets", "steps", "stats", "table", "bars", "compare", "timeline", "note", "links"]),
                "heading": ClaudeAPI.string("A short heading for the card (optional)"),
                "text": ClaudeAPI.string("For text and note: a few sentences in your own words"),
                "items": ["type": "array", "description": "For bullets and steps: the lines, short",
                          "items": ["type": "string"]],
                "stats": ["type": "array", "description": "For stats: 2 to 6 big numbers",
                          "items": ["type": "object", "properties": [
                            "label": ClaudeAPI.string("What it is, e.g. 256 GB"),
                            "value": ClaudeAPI.string("The number as shown, e.g. $1,999"),
                            "note": ClaudeAPI.string("A few words under it (optional)")]]],
                "columns": ["type": "array", "description": "For table: the column names. For compare: one object per option",
                            "items": ["anyOf": [["type": "string"],
                                                ["type": "object", "properties": [
                                                    "name": ClaudeAPI.string("The option's name"),
                                                    "lines": strings]]]]],
                "rows": ["type": "array", "description": "For table: each row's cells, in column order",
                         "items": strings],
                "unit": ClaudeAPI.string("For bars: the unit after each value, e.g. hours, $, km"),
                "bars": ["type": "array", "description": "For bars: up to 12 labelled values",
                         "items": ["type": "object", "properties": [
                            "label": ClaudeAPI.string("Label"), "value": ClaudeAPI.number("Value")]]],
                "events": ["type": "array", "description": "For timeline: in order",
                           "items": ["type": "object", "properties": [
                            "when": ClaudeAPI.string("Time or date"), "what": ClaudeAPI.string("What happens")]]],
                "links": ["type": "array", "description": "For links: sources the user can open (only real addresses from your search)",
                          "items": ["type": "object", "properties": [
                            "title": ClaudeAPI.string("Title"), "url": ClaudeAPI.string("https address")]]]
            ],
            "required": ["type"]
        ]
        return ClaudeAPI.tool(toolName, "Draw your own screen in full-screen Joey to show an answer, instead of opening a website: a title and up to 8 blocks (text, bullets, steps, stats, table, bars, compare, timeline, note, links). Use it for anything with more than a couple of facts: search results, prices and options, comparisons, how-tos, recipes, schedules, scores, explanations. Put the key numbers in stats first. Write everything in your own words and only what you actually found or know; never make up numbers. Use action close for \u{201C}close that\u{201D}. Keep your spoken reply to 1 to 3 sentences; the screen holds the detail.", [
            "action": ClaudeAPI.choice("show (default) or close", ["show", "close"]),
            "title": ClaudeAPI.string("The screen's title, e.g. iPhone 17 Pro prices"),
            "subtitle": ClaudeAPI.string("One line under the title (optional), e.g. Apple Australia, 12 Dec"),
            "blocks": ["type": "array", "description": "The cards, in order", "items": block]
        ])
    }

    func close() {
        withAnimation(.easeInOut(duration: 0.45)) { shown = nil }
    }

    func back() {
        guard let previous = history.popLast() else { close(); return }
        withAnimation(.easeInOut(duration: 0.4)) { shown = previous }
    }

    /// Joey's answer for draw_screen.
    func joey(_ input: [String: Any]) -> String {
        guard JarvisCardsSettings.isOn else {
            return "Drawing screens is switched off (Settings, Joey, Full-screen Joey look). Answer in words instead."
        }
        guard TapIn.shared.state != .away else {
            return "Tap In is Away, so nothing is shown. Say so in one short sentence."
        }
        if (input["action"] as? String) == "close" {
            guard shown != nil else { return "Nothing is on screen. Say so briefly." }
            close()
            return "Closed. Confirm in a few words."
        }
        let blocks = ((input["blocks"] as? [[String: Any]]) ?? []).prefix(8).compactMap(Self.block)
        let title = (input["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty || !blocks.isEmpty else {
            return "There was nothing to draw: give a title and at least one block."
        }
        let card = JarvisCard(title: title.isEmpty ? "Here you go" : title,
                              subtitle: (input["subtitle"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                              blocks: blocks)
        Jarvis.shared.present()
        // A map and a drawn screen don't stack: the newer one wins.
        if JarvisMap.shared.shown != nil { JarvisMap.shared.close() }
        if let current = shown {
            history.append(current)
            if history.count > 10 { history.removeFirst() }
        }
        withAnimation(.easeInOut(duration: 0.5)) { shown = card }
        return "Drawn on full-screen Joey: \u{201C}\(card.title)\u{201D} with \(blocks.count) card\(blocks.count == 1 ? "" : "s"). Now give a short spoken summary (1 to 3 sentences); don't read the screen out."
    }

    // MARK: Reading the blocks

    private static func strings(_ value: Any?) -> [String] {
        ((value as? [Any]) ?? []).compactMap { item in
            let text = (item as? String ?? (item as? NSNumber)?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
    }

    private static func objects(_ value: Any?) -> [[String: Any]] { (value as? [[String: Any]]) ?? [] }

    private static func text(_ object: [String: Any], _ key: String) -> String {
        if let number = object[key] as? NSNumber { return number.stringValue }
        return (object[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func block(_ raw: [String: Any]) -> JarvisCard.Block? {
        let heading = text(raw, "heading")
        let kind: JarvisCard.Kind
        switch raw["type"] as? String ?? "" {
        case "text":
            let body = text(raw, "text"); guard !body.isEmpty else { return nil }
            kind = .text(body)
        case "note":
            let body = text(raw, "text"); guard !body.isEmpty else { return nil }
            kind = .note(body)
        case "bullets":
            let items = Array(strings(raw["items"]).prefix(14)); guard !items.isEmpty else { return nil }
            kind = .bullets(items)
        case "steps":
            let items = Array(strings(raw["items"]).prefix(14)); guard !items.isEmpty else { return nil }
            kind = .steps(items)
        case "stats":
            let stats = objects(raw["stats"]).prefix(6).map { JarvisCard.Stat(label: text($0, "label"), value: text($0, "value"), note: text($0, "note")) }
                .filter { !$0.value.isEmpty }
            guard !stats.isEmpty else { return nil }
            kind = .stats(Array(stats))
        case "table":
            let columns = Array(strings(raw["columns"]).prefix(6))
            let rows = ((raw["rows"] as? [Any]) ?? []).prefix(20).map { strings($0) }.filter { !$0.isEmpty }
            guard !columns.isEmpty, !rows.isEmpty else { return nil }
            kind = .table(columns: columns, rows: Array(rows))
        case "bars":
            let bars = objects(raw["bars"]).prefix(12).compactMap { item -> JarvisCard.Bar? in
                let value = (item["value"] as? NSNumber)?.doubleValue ?? Double(text(item, "value")) ?? .nan
                return value.isFinite ? JarvisCard.Bar(label: text(item, "label"), value: value) : nil
            }
            guard !bars.isEmpty else { return nil }
            kind = .bars(unit: text(raw, "unit"), Array(bars))
        case "compare":
            let columns = objects(raw["columns"]).prefix(4).map { JarvisCard.Column(name: text($0, "name"), lines: Array(strings($0["lines"]).prefix(10))) }
                .filter { !$0.name.isEmpty }
            guard !columns.isEmpty else { return nil }
            kind = .compare(Array(columns))
        case "timeline":
            let events = objects(raw["events"]).prefix(14).map { JarvisCard.Event(when: text($0, "when"), what: text($0, "what")) }
                .filter { !$0.what.isEmpty }
            guard !events.isEmpty else { return nil }
            kind = .timeline(Array(events))
        case "links":
            // Only real web addresses; nothing is opened until the user clicks one.
            let links = objects(raw["links"]).prefix(8).compactMap { item -> JarvisCard.Link? in
                let url = text(item, "url")
                guard let parsed = URL(string: url), parsed.scheme == "https" || parsed.scheme == "http" else { return nil }
                let title = text(item, "title")
                return JarvisCard.Link(title: title.isEmpty ? (parsed.host ?? url) : title, url: url)
            }
            guard !links.isEmpty else { return nil }
            kind = .links(Array(links))
        default:
            return nil
        }
        return JarvisCard.Block(heading: heading, kind: kind)
    }
}

// MARK: - Drawing it

/// The full-screen screen Joey drew, with his core moving down to the corner.
struct JarvisCardOverlay: View {
    var card: JarvisCard
    var mood: JarvisMood
    @ObservedObject private var cards = JarvisCards.shared
    @State private var docked = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                JarvisStyle.ink.opacity(0.94).ignoresSafeArea()
                JarvisGrid().opacity(0.35).allowsHitTesting(false)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        layout(width: geo.size.width - 80)
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, 56)
                    .padding(.bottom, 160)
                    .frame(maxWidth: 1400, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .id(card.id)

                let core: CGFloat = docked ? 110 : 240
                Reactor(mood: mood, boot: 99, size: core)
                    .frame(width: core, height: core)
                    .position(docked ? CGPoint(x: geo.size.width - 92, y: geo.size.height - 92)
                                     : CGPoint(x: geo.size.width / 2, y: geo.size.height / 2))
                    .allowsHitTesting(false)
            }
        }
        .onAppear { withAnimation(.spring(duration: 0.8, bounce: 0.15).delay(0.1)) { docked = true } }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(Jarvis.displayName.uppercased()).font(JarvisStyle.label(10)).tracking(5).foregroundStyle(JarvisStyle.cyan.opacity(0.7))
                Text(card.title).font(JarvisStyle.title(34)).foregroundStyle(JarvisStyle.text)
                if !card.subtitle.isEmpty {
                    Text(card.subtitle).font(.system(size: 14, weight: .light)).foregroundStyle(JarvisStyle.dim)
                }
            }
            Spacer()
            HStack(spacing: 8) {
                if cards.canGoBack { pill("Back") { cards.back() } }
                pill("Close  (Esc)") { cards.close() }
            }
        }
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(JarvisStyle.label(9))
            .foregroundStyle(JarvisStyle.cyan)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(JarvisStyle.cyan.opacity(0.5)))
    }

    /// Wide blocks get a row of their own; the others sit two or three to a row.
    @ViewBuilder
    private func layout(width: CGFloat) -> some View {
        let perRow = width > 1100 ? 3 : (width > 700 ? 2 : 1)
        let rows = Self.rows(card.blocks, perRow: perRow)
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(alignment: .top, spacing: 16) {
                    ForEach(row) { block in
                        JarvisCardBlockView(block: block)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .opacity(docked ? 1 : 0)
                .offset(y: docked ? 0 : 20)
                .animation(.easeOut(duration: 0.4).delay(0.15 + Double(index) * 0.08), value: docked)
            }
        }
    }

    private static func rows(_ blocks: [JarvisCard.Block], perRow: Int) -> [[JarvisCard.Block]] {
        var rows: [[JarvisCard.Block]] = []
        var current: [JarvisCard.Block] = []
        for block in blocks {
            if block.wide {
                if !current.isEmpty { rows.append(current); current = [] }
                rows.append([block])
            } else {
                current.append(block)
                if current.count == perRow { rows.append(current); current = [] }
            }
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }
}

/// One card, drawn in Joey's panel style (JarvisPanel's look).
struct JarvisCardBlockView: View {
    var block: JarvisCard.Block

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !block.heading.isEmpty {
                Text(block.heading.uppercased()).font(JarvisStyle.label(10)).tracking(3).foregroundStyle(JarvisStyle.cyan.opacity(0.85))
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(red: 0.03, green: 0.09, blue: 0.14).opacity(0.62))
                RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(JarvisStyle.cyan.opacity(0.28), lineWidth: 1)
                CornerTicks().stroke(JarvisStyle.cyan.opacity(0.9), lineWidth: 1.5)
            }
        )
    }

    private var body15: Font { .system(size: 15, weight: .light) }

    @ViewBuilder
    private var content: some View {
        switch block.kind {
        case .text(let text):
            Text(text).font(body15).foregroundStyle(JarvisStyle.text).fixedSize(horizontal: false, vertical: true)
        case .note(let text):
            HStack(alignment: .top, spacing: 10) {
                Rectangle().fill(JarvisStyle.amber).frame(width: 3)
                Text(text).font(body15).foregroundStyle(JarvisStyle.text).fixedSize(horizontal: false, vertical: true)
            }
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle().fill(JarvisStyle.cyan).frame(width: 5, height: 5)
                        Text(item).font(body15).foregroundStyle(JarvisStyle.text).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .steps(let items):
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)").font(JarvisStyle.label(11)).foregroundStyle(JarvisStyle.cyan)
                            .frame(width: 24, height: 24)
                            .overlay(Circle().stroke(JarvisStyle.cyan.opacity(0.6)))
                        Text(item).font(body15).foregroundStyle(JarvisStyle.text).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .stats(let stats):
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 14)], alignment: .leading, spacing: 14) {
                ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(stat.value).font(.system(size: 30, weight: .light, design: .rounded)).monospacedDigit()
                            .foregroundStyle(JarvisStyle.text).lineLimit(1).minimumScaleFactor(0.5)
                        Text(stat.label).font(JarvisStyle.label(9)).foregroundStyle(JarvisStyle.cyan.opacity(0.85))
                        if !stat.note.isEmpty {
                            Text(stat.note).font(.system(size: 12, weight: .light)).foregroundStyle(JarvisStyle.dim)
                        }
                    }
                }
            }
        case .table(let columns, let rows):
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    ForEach(Array(columns.enumerated()), id: \.offset) { _, name in
                        Text(name.uppercased()).font(JarvisStyle.label(9)).foregroundStyle(JarvisStyle.cyan.opacity(0.85))
                    }
                }
                Divider().overlay(JarvisStyle.cyan.opacity(0.3))
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(0..<columns.count, id: \.self) { index in
                            Text(index < row.count ? row[index] : "")
                                .font(.system(size: 14, weight: index == 0 ? .regular : .light))
                                .foregroundStyle(JarvisStyle.text)
                        }
                    }
                }
            }
        case .bars(let unit, let bars):
            let top = max(bars.map(\.value).max() ?? 1, 0.0001)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(bars.enumerated()), id: \.offset) { _, bar in
                    HStack(spacing: 12) {
                        Text(bar.label).font(.system(size: 13, weight: .light)).foregroundStyle(JarvisStyle.text)
                            .frame(width: 150, alignment: .leading).lineLimit(1)
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(LinearGradient(colors: [JarvisStyle.blue, JarvisStyle.cyan], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(2, geo.size.width * CGFloat(max(0, bar.value) / top)))
                        }
                        .frame(height: 12)
                        Text(Self.number(bar.value, unit: unit)).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.text)
                            .frame(width: 90, alignment: .trailing)
                    }
                }
            }
        case .compare(let columns):
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(column.name).font(JarvisStyle.title(18)).foregroundStyle(JarvisStyle.text)
                        Rectangle().fill(JarvisStyle.cyan.opacity(0.4)).frame(height: 1)
                        ForEach(Array(column.lines.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.system(size: 14, weight: .light)).foregroundStyle(JarvisStyle.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        case .timeline(let events):
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(events.enumerated()), id: \.offset) { index, event in
                    HStack(alignment: .top, spacing: 14) {
                        Text(event.when).font(JarvisStyle.label(10)).foregroundStyle(JarvisStyle.cyan)
                            .frame(width: 110, alignment: .trailing)
                        VStack(spacing: 0) {
                            Circle().stroke(JarvisStyle.cyan, lineWidth: 1.5).frame(width: 9, height: 9).padding(.top, 3)
                            if index < events.count - 1 {
                                Rectangle().fill(JarvisStyle.cyan.opacity(0.3)).frame(width: 1).frame(minHeight: 22)
                            }
                        }
                        Text(event.what).font(.system(size: 14, weight: .light)).foregroundStyle(JarvisStyle.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 10)
                    }
                }
            }
        case .links(let links):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                    Button {
                        // Opens only when clicked, in the user's own browser.
                        if let url = URL(string: link.url) { NSWorkspace.shared.open(url) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.up.right.square").foregroundStyle(JarvisStyle.cyan)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(link.title).font(.system(size: 14)).foregroundStyle(JarvisStyle.text).lineLimit(1)
                                Text(URL(string: link.url)?.host ?? link.url).font(.system(size: 11, weight: .light)).foregroundStyle(JarvisStyle.dim)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private static func number(_ value: Double, unit: String) -> String {
        let shown = value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
        if unit == "$" { return "$" + shown }
        return unit.isEmpty ? shown : "\(shown) \(unit)"
    }
}

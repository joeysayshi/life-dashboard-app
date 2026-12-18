import SwiftUI
import Charts

struct MetricsView: View {
    @EnvironmentObject var store: AppStore
    @State private var editing: Metric? = nil
    @State private var range: MetricRange = .quarter

    enum MetricRange: String, CaseIterable, Identifiable {
        case month = "30 days"
        case quarter = "90 days"
        case year = "1 year"
        case all = "All"

        var id: String { rawValue }

        var days: Int? {
            switch self {
            case .month: return 30
            case .quarter: return 90
            case .year: return 365
            case .all: return nil
            }
        }
    }

    private struct Preset: Identifiable {
        var name: String
        var unit: String
        var symbol: String
        var area: LifeArea
        var higherIsBetter: Bool
        var id: String { name }
    }

    private let presets = [
        Preset(name: "Weight", unit: "kg", symbol: "scalemass.fill", area: .health, higherIsBetter: false),
        Preset(name: "Steps", unit: "steps", symbol: "figure.walk", area: .health, higherIsBetter: true),
        Preset(name: "Savings", unit: "$", symbol: "banknote.fill", area: .money, higherIsBetter: true),
        Preset(name: "Screen time", unit: "h", symbol: "iphone", area: .mind, higherIsBetter: false),
        Preset(name: "Pages read", unit: "pages", symbol: "book.fill", area: .mind, higherIsBetter: true)
    ]

    private func blank() -> Metric {
        Metric(name: "", unit: "", symbol: "chart.line.uptrend.xyaxis", area: .health, higherIsBetter: true, entries: [])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Metrics", subtitle: "Any number worth watching over time.") {
                    HStack(spacing: 12) {
                        Picker("Range", selection: $range) {
                            ForEach(MetricRange.allCases) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 300)
                        Button {
                            editing = blank()
                        } label: {
                            Label("New metric", systemImage: "plus")
                        }
                    }
                }

                if store.data.metrics.isEmpty {
                    Surface {
                        VStack(spacing: 12) {
                            EmptyHint(symbol: "chart.xyaxis.line", title: "Nothing tracked yet",
                                      message: "Start with one of these, or make your own.")
                            HStack(spacing: 8) {
                                ForEach(presets) { preset in
                                    Button(preset.name) {
                                        store.saveMetric(Metric(name: preset.name, unit: preset.unit, symbol: preset.symbol,
                                                                area: preset.area, higherIsBetter: preset.higherIsBetter, entries: []))
                                    }
                                }
                            }
                            .padding(.bottom, 8)
                        }
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: Theme.gap, alignment: .top)],
                          alignment: .leading, spacing: Theme.gap) {
                    ForEach(store.data.metrics) { metric in
                        MetricCard(metric: metric, days: range.days) {
                            editing = metric
                        }
                    }
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .sheet(item: $editing) { metric in
            MetricEditor(metric: metric, isNew: !store.data.metrics.contains { $0.id == metric.id })
        }
    }
}

// MARK: - Card

private struct MetricCard: View {
    @EnvironmentObject var store: AppStore
    var metric: Metric
    var days: Int?
    var onEdit: () -> Void

    @State private var input = ""
    @State private var hovered: Date? = nil

    private var visible: [MetricEntry] {
        let all = metric.sorted
        guard let days else { return all }
        let cutoff = Day.adding(-days, to: Day.start(Date()))
        return all.filter { $0.date >= cutoff }
    }

    private var domain: ClosedRange<Double> {
        let values = visible.map { $0.value }
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        if low == high {
            let pad = max(1, abs(low) * 0.05)
            return (low - pad)...(high + pad)
        }
        let pad = (high - low) * 0.15
        return (low - pad)...(high + pad)
    }

    private var hoveredEntry: MetricEntry? {
        guard let hovered else { return nil }
        return visible.min { abs($0.date.timeIntervalSince(hovered)) < abs($1.date.timeIntervalSince(hovered)) }
    }

    private func format(_ value: Double) -> String {
        if abs(value) >= 1000 {
            return value.formatted(.number.precision(.fractionLength(0)))
        }
        return value.compact
    }

    /// Currency symbols read better in front of the number.
    private var unitIsPrefix: Bool {
        ["$", "A$", "US$", "€", "£", "¥"].contains(metric.unit)
    }

    private func valueText(_ entry: MetricEntry?) -> String {
        guard let entry else { return "–" }
        return unitIsPrefix ? metric.unit + format(entry.value) : format(entry.value)
    }

    private var parsedInput: Double? {
        let cleaned = input
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .trimmingCharacters(in: .whitespaces)
        return Double(cleaned)
    }

    private func submit() {
        guard let value = parsedInput else { return }
        store.logMetric(metric.id, value: value)
        input = ""
    }

    var body: some View {
        let entries = visible
        let color = metric.area.color
        let shown = hoveredEntry ?? metric.latest

        Surface {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    SymbolBadge(symbol: metric.symbol, color: color, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(metric.name)
                            .font(.headline)
                        AreaTag(area: metric.area)
                    }
                    Spacer(minLength: 4)
                    Menu {
                        Button("Edit…", action: onEdit)
                        Button("Remove latest entry") {
                            guard let latest = metric.latest else { return }
                            var copy = metric
                            copy.entries.removeAll { $0.id == latest.id }
                            store.saveMetric(copy)
                        }
                        .disabled(metric.entries.isEmpty)
                        Divider()
                        Button("Delete metric", role: .destructive) {
                            store.deleteMetric(metric.id)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(valueText(shown))
                        .font(.stat(30))
                    if !unitIsPrefix {
                        Text(metric.unit)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if let entry = hoveredEntry {
                        Text(entry.date.formatted(.dateTime.day().month(.abbreviated).year()))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else if let delta = metric.delta, let previous = metric.previous {
                        DeltaLabel(delta: delta, text: format(abs(delta)), higherIsBetter: metric.higherIsBetter,
                                   since: previous.date)
                    }
                }

                if entries.isEmpty {
                    Text(metric.entries.isEmpty ? "Log a first value to start the chart." : "No entries in this range.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 130, alignment: .center)
                } else {
                    Chart {
                        ForEach(entries) { entry in
                            AreaMark(
                                x: .value("Date", entry.date),
                                yStart: .value("Floor", domain.lowerBound),
                                yEnd: .value(metric.name, entry.value)
                            )
                            .foregroundStyle(color.opacity(0.10))
                            .interpolationMethod(.monotone)

                            LineMark(
                                x: .value("Date", entry.date),
                                y: .value(metric.name, entry.value)
                            )
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.monotone)
                        }
                        if let marker = hoveredEntry ?? entries.last {
                            if hoveredEntry != nil {
                                RuleMark(x: .value("Date", marker.date))
                                    .foregroundStyle(Color.primary.opacity(0.25))
                                    .lineStyle(StrokeStyle(lineWidth: 1))
                            }
                            PointMark(
                                x: .value("Date", marker.date),
                                y: .value(metric.name, marker.value)
                            )
                            .foregroundStyle(color)
                            .symbolSize(70)
                        }
                    }
                    .chartYScale(domain: domain)
                    .chartXSelection(value: $hovered)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                            AxisTick()
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 3))
                    }
                    .frame(height: 130)
                    .accessibilityLabel("\(metric.name) over time")
                }

                HStack(spacing: 8) {
                    TextField("Today's value", text: $input)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 160)
                        .onSubmit(submit)
                    Button("Log", action: submit)
                        .disabled(parsedInput == nil)
                    Spacer()
                    Text("\(metric.entries.count) \(metric.entries.count == 1 ? "entry" : "entries")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Change since the previous entry, with an arrow and a good/bad colour on the arrow only.
struct DeltaLabel: View {
    var delta: Double
    var text: String
    var higherIsBetter: Bool
    var since: Date

    var body: some View {
        let isUp = delta > 0
        let isGood = delta == 0 ? true : (isUp == higherIsBetter)
        HStack(spacing: 4) {
            if delta != 0 {
                Image(systemName: isUp ? "arrow.up.right" : "arrow.down.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isGood ? Theme.good : Theme.warn)
            }
            Text(delta == 0 ? "No change since \(since.formatted(.dateTime.day().month(.abbreviated)))"
                 : "\(text) since \(since.formatted(.dateTime.day().month(.abbreviated)))")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Editor

struct MetricEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Metric
    var isNew: Bool

    init(metric: Metric, isNew: Bool) {
        _draft = State(initialValue: metric)
        self.isNew = isNew
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(isNew ? "New metric" : "Metric") {
                    TextField("Name", text: $draft.name, prompt: Text("Resting heart rate"))
                    TextField("Unit", text: $draft.unit, prompt: Text("bpm"))
                    AreaPicker(selection: $draft.area)
                    Picker("A good trend is", selection: $draft.higherIsBetter) {
                        Text("Going up").tag(true)
                        Text("Going down").tag(false)
                    }
                }
                Section("Icon") {
                    SymbolPicker(selection: $draft.symbol, color: draft.area.color)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add metric" : "Save changes") {
                    var result = draft
                    result.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    result.unit = draft.unit.trimmingCharacters(in: .whitespacesAndNewlines)
                    store.saveMetric(result)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 480, height: 480)
    }
}

import SwiftUI
import AppKit

// MARK: - Today screen extras (overnight, 12–13 Dec)

/// Six small panels for the Today screen, each behind its own switch (all off at first) in
/// Settings, General, "Today screen extras". They sit together right under Clocks.
///
/// - Day progress: how far through the day, week, month and year you are, as thin bars.
/// - Sky: sunrise, sunset and how long the day is (from the weather Today already gets), and the
///   moon tonight with the next full or new moon (worked out on this Mac).
/// - Scratchpad: a box for a quick note that's kept until you clear it (UserDefaults today.scratch).
/// - Recently copied: the last five things in Clipboard History; click one to copy it again. Only
///   shows while Clipboard History is on.
/// - Quicklinks: your ⌘K quicklinks (the ones without a search word) as buttons.
/// - This Mac: free disk space, how long since it started, and whether new code is waiting to build.
/// Plus "Week 50" beside the date at the top of Today (today.weekNumber, off).
/// Nothing goes online that wasn't already; nothing here touches Tap In.
enum TodayExtras {
    static let progressKey = "today.progress"
    static let skyKey = "today.sky"
    static let scratchKey = "today.scratchpad"
    static let scratchTextKey = "today.scratch"
    static let clipsKey = "today.clips"
    static let linksKey = "today.quicklinks"
    static let macKey = "today.mac"
    static let weekKey = "today.weekNumber"
}

/// Every extra panel that's switched on, in order.
struct TodayExtrasPanels: View {
    @AppStorage(TodayExtras.progressKey) private var progress = false
    @AppStorage(TodayExtras.skyKey) private var sky = false
    @AppStorage(TodayExtras.scratchKey) private var scratch = false
    @AppStorage(TodayExtras.clipsKey) private var clips = false
    @AppStorage(TodayExtras.linksKey) private var links = false
    @AppStorage(TodayExtras.macKey) private var mac = false
    @AppStorage(TodayFreeTime.key) private var freeTime = false
    @AppStorage(TodayBreathe.key) private var breathe = false
    @AppStorage(TodayToolboxPanel.key) private var toolbox = false

    var body: some View {
        // Countdowns, next alarm and starred tools (Services/JoeyToolbox.swift).
        if toolbox { TodayToolboxPanel() }
        // A Breathe button with today's breaks and the last seven days (Views/Today/TodayBreathe.swift).
        if breathe { TodayBreathePanel() }
        // Gaps in the calendar left today (Views/Today/TodayFreeTime.swift).
        if freeTime { TodayFreeTimePanel() }
        if progress { TodayProgressPanel() }
        if sky { TodaySkyPanel() }
        if scratch { TodayScratchPanel() }
        if clips { TodayClipsPanel() }
        if links { TodayQuicklinksPanel() }
        if mac { TodayMacPanel() }
    }
}

// MARK: Week number beside the date

struct TodayWeekNumber: View {
    @AppStorage(TodayExtras.weekKey) private var isOn = false
    var date: Date

    var body: some View {
        if isOn {
            let week = Calendar(identifier: .iso8601).component(.weekOfYear, from: date)
            Text("Week \(week)")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .help("ISO week number")
        }
    }
}

// MARK: Day progress

private struct TodayProgressPanel: View {
    var body: some View {
        Panel("Progress") {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let rows = Self.rows(context.date)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(rows, id: \.0) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(row.0).font(.callout)
                                Spacer()
                                Text("\(Int((row.1 * 100).rounded(.down)))%")
                                    .font(.stat(13))
                                    .monospacedDigit()
                                Text(row.2)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 70, alignment: .trailing)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Theme.track)
                                    Capsule().fill(Theme.accent).frame(width: max(4, geo.size.width * row.1))
                                }
                            }
                            .frame(height: 5)
                        }
                    }
                }
            }
        }
    }

    /// (name, fraction gone, what's left).
    static func rows(_ now: Date) -> [(String, Double, String)] {
        let cal = Calendar.current
        func part(_ unit: Calendar.Component, _ name: String) -> (String, Double, String) {
            guard let span = cal.dateInterval(of: unit, for: now) else { return (name, 0, "") }
            let fraction = max(0, min(1, now.timeIntervalSince(span.start) / span.duration))
            let left = span.end.timeIntervalSince(now)
            let text: String
            if left >= 86_400 * 2 { text = "\(Int(left / 86_400)) days left" }
            else if left >= 3600 { text = "\(Int(left / 3600)) h left" }
            else { text = "\(Int(left / 60)) min left" }
            return (name, fraction, text)
        }
        return [part(.day, "Today"), part(.weekOfYear, "This week"), part(.month, now.formatted(.dateTime.month(.wide))),
                part(.year, now.formatted(.dateTime.year()))]
    }
}

// MARK: Sky

private struct TodaySkyPanel: View {
    @EnvironmentObject var weather: WeatherService

    var body: some View {
        Panel("Sky") {
            TimelineView(.periodic(from: .now, by: 300)) { context in
                let moon = LauncherToolsCore.moonPhase(context.date)
                VStack(alignment: .leading, spacing: 10) {
                    if let rise = weather.snapshot?.sunrise, let set = weather.snapshot?.sunset {
                        HStack(spacing: 18) {
                            Label(rise.formatted(date: .omitted, time: .shortened), systemImage: "sunrise.fill")
                            Label(set.formatted(date: .omitted, time: .shortened), systemImage: "sunset.fill")
                            Spacer(minLength: 0)
                            Text(Self.length(set.timeIntervalSince(rise)) + " of daylight")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .symbolRenderingMode(.multicolor)
                        .font(.callout)
                    }
                    HStack(spacing: 10) {
                        Image(systemName: moon.symbol)
                            .font(.system(size: 26))
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(moon.name).font(.callout.weight(.medium))
                            Text("\(moon.lit)% lit · " + (moon.daysToFull <= moon.daysToNew
                                 ? (moon.daysToFull == 0 ? "full tonight" : "full in \(moon.daysToFull) day\(moon.daysToFull == 1 ? "" : "s")")
                                 : (moon.daysToNew == 0 ? "new moon tonight" : "new moon in \(moon.daysToNew) day\(moon.daysToNew == 1 ? "" : "s")")))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    static func length(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        return "\(minutes / 60) h \(minutes % 60) min"
    }
}

// MARK: Scratchpad

private struct TodayScratchPanel: View {
    @AppStorage(TodayExtras.scratchTextKey) private var text = ""

    var body: some View {
        Panel("Scratchpad") {
            HStack(spacing: 10) {
                Button { Paste.copy(text, message: "Copied the scratchpad") } label: { Image(systemName: "doc.on.doc") }
                    .help("Copy it all")
                    .disabled(text.isEmpty)
                Button { text = "" } label: { Image(systemName: "trash") }
                    .help("Clear it")
                    .disabled(text.isEmpty)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        } content: {
            TextEditor(text: $text)
                .font(.callout)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 90, maxHeight: 220)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("A phone number, a thought, anything for later. It stays until you clear it.")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 1)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

// MARK: Recently copied

private struct TodayClipsPanel: View {
    @ObservedObject private var history = ClipboardHistory.shared

    var body: some View {
        if history.isOn, !history.items.isEmpty {
            Panel("Recently copied") {
                Text("Click to copy again")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } content: {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(history.items.prefix(5)) { item in
                        Button { history.copy(item) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: item.kind == .link ? "link" : (item.kind == .files ? "doc" : "text.alignleft"))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16)
                                Text(item.title)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 6)
                                Text(item.date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: Quicklinks

private struct TodayQuicklinksPanel: View {
    @ObservedObject private var library = LauncherLibrary.shared

    var body: some View {
        let links = library.allQuicklinks.filter { !$0.needsQuery }
        if !links.isEmpty {
            Panel("Quicklinks") {
                FlowRows(links) { link in
                    Button { link.open("") } label: {
                        Label(link.name, systemImage: link.symbol)
                            .font(.callout)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Theme.track.opacity(0.6)))
                    }
                    .buttonStyle(.plain)
                    .help(link.url)
                }
            }
        }
    }
}

/// Simple wrapping rows of chips.
private struct FlowRows<Item: Identifiable, Chip: View>: View {
    var items: [Item]
    var chip: (Item) -> Chip
    init(_ items: [Item], @ViewBuilder chip: @escaping (Item) -> Chip) {
        self.items = items
        self.chip = chip
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(items) { chip($0) }
        }
    }
}

// MARK: This Mac

private struct TodayMacPanel: View {
    var body: some View {
        Panel("This Mac") {
            TimelineView(.periodic(from: .now, by: 120)) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    if let disk = Self.disk() {
                        HStack {
                            Label("Disk", systemImage: "internaldrive")
                            Spacer()
                            Text(disk.text).foregroundStyle(disk.low ? Theme.warn : .secondary)
                        }
                    }
                    HStack {
                        Label("Running for", systemImage: "power")
                        Spacer()
                        Text(Self.uptime()).foregroundStyle(.secondary)
                    }
                    HStack {
                        Label("Memory", systemImage: "memorychip")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory))
                            .foregroundStyle(.secondary)
                    }
                    if let address = LauncherTools.addresses().first(where: { !$0.address.contains(":") }) {
                        HStack {
                            Label("Network address", systemImage: "network")
                            Spacer()
                            Text(address.address).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
                .font(.callout)
            }
        }
    }

    static func disk() -> (text: String, low: Bool)? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
              let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity, total > 0 else { return nil }
        let fraction = Double(free) / Double(total)
        return ("\(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) free of \(ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file))", fraction < 0.1)
    }

    static func uptime() -> String {
        let total = Int(ProcessInfo.processInfo.systemUptime), days = total / 86_400, hours = (total % 86_400) / 3600
        return days > 0 ? "\(days) day\(days == 1 ? "" : "s"), \(hours) h" : "\(hours) h \((total % 3600) / 60) min"
    }
}

// MARK: - Settings

/// Settings, General, "Today screen extras".
struct TodayExtrasSettings: View {
    @AppStorage(TodayExtras.progressKey) private var progress = false
    @AppStorage(TodayExtras.skyKey) private var sky = false
    @AppStorage(TodayExtras.scratchKey) private var scratch = false
    @AppStorage(TodayExtras.clipsKey) private var clips = false
    @AppStorage(TodayExtras.linksKey) private var links = false
    @AppStorage(TodayExtras.macKey) private var mac = false
    @AppStorage(TodayExtras.weekKey) private var week = false
    @AppStorage(TodayFreeTime.key) private var freeTime = false
    @AppStorage(TodayFreeTime.wearKey) private var wear = false
    @AppStorage(TodayBreathe.key) private var breathe = false
    @AppStorage(TodayBreathe.runKey) private var breatheRun = false

    var body: some View {
        Toggle("Free time: gaps in today's calendar, with a Focus button", isOn: $freeTime)
        Toggle("Breathe: start a break, with today's count and the last seven days", isOn: $breathe)
        // Days in a row and the evening note (Views/Today/TodayBreathe.swift).
        Toggle("Show days in a row, with a note in the evening when the run would end tonight", isOn: $breatheRun)
            .padding(.leading, 20)
            .disabled(!breathe)
        Toggle("Progress: how far through the day, week, month and year", isOn: $progress)
        Toggle("Sky: sunrise, sunset, daylight and the moon tonight", isOn: $sky)
        Toggle("Scratchpad: a box for a quick note", isOn: $scratch)
        Toggle("Recently copied: the last five things from Clipboard History", isOn: $clips)
        Toggle("Quicklinks: your ⌘K quicklinks as buttons", isOn: $links)
        Toggle("This Mac: disk space, how long it's been running, network address", isOn: $mac)
        Toggle("Show the week number beside the date", isOn: $week)
        TodayToolboxSettings()
        Toggle("What to wear, under the weather at the top (\u{201C}Bring a jacket\u{201D})", isOn: $wear)
        Text("These panels sit under Clocks on the Today screen. Everything is worked out on this Mac.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

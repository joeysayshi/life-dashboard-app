import WidgetKit
import SwiftUI
import AppIntents
import ActivityKit

// The one extension (free Apple account: few App IDs, so everything lives here): Joey's core with
// tap-to-talk, Today, Weather and Home (Google Home buttons that run without opening the app), the
// Mac's status, the Live Activity while Joey thinks and talks, and the "Talk to Joey" control for
// Control Center, the Lock Screen and the Action Button. Data comes from the snapshot the app keeps
// in the App Group (WidgetSnapshot); the Mac widget also asks the Mac directly when it can.

@main
struct JoeyWidgetBundle: WidgetBundle {
    var body: some Widget {
        CoreWidget()
        TodayWidget()
        WeatherHomeWidget()
        MacWidget()
        UsualTimerWidget()
        JoeyLiveActivity()
        MacTimerActivity()
        if #available(iOS 18.0, *) {
            TalkControl()
            AddTaskControl()
        }
    }
}

private enum Look {
    static let cyan = Color(red: 0x4F / 255, green: 0xD8 / 255, blue: 0xF5 / 255)
    static let amber = Color(red: 0xF5 / 255, green: 0xB9 / 255, blue: 0x4F / 255)
    static let coral = Color(red: 0xF5 / 255, green: 0x73 / 255, blue: 0x6A / 255)
    static let navy = Color(red: 0x06 / 255, green: 0x10 / 255, blue: 0x19 / 255)
    static let green = Color(red: 0x2D / 255, green: 0xB8 / 255, blue: 0x84 / 255)

    static func color(_ mode: String) -> Color {
        switch mode {
        case "listening": return coral
        case "thinking": return amber
        default: return cyan
        }
    }

    static func word(_ mode: String) -> String {
        switch mode {
        case "listening": return "Listening"
        case "thinking": return "Thinking"
        case "talking", "speaking": return "Talking"
        case "away": return "Away"
        case "off": return "Off"
        default: return "Ready"
        }
    }

    static let mono = Font.system(size: 11, weight: .semibold, design: .monospaced)
}

/// The core, drawn still (widgets don't animate): rings and a glowing centre.
private struct StillCore: View {
    var mode: String
    var size: CGFloat

    var body: some View {
        let color = Look.color(mode)
        ZStack {
            Circle().fill(RadialGradient(colors: [color.opacity(0.45), .clear], center: .center, startRadius: 0, endRadius: size * 0.55))
            Circle().stroke(color.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [size * 0.02, size * 0.035])).padding(size * 0.02)
            Circle().trim(from: 0, to: 0.72).stroke(color.opacity(0.8), style: StrokeStyle(lineWidth: max(1.5, size * 0.03), lineCap: .round))
                .rotationEffect(.degrees(-40)).padding(size * 0.12)
            Circle().trim(from: 0.1, to: 0.35).stroke(color, style: StrokeStyle(lineWidth: max(1.5, size * 0.035), lineCap: .round))
                .rotationEffect(.degrees(70)).padding(size * 0.2)
            Circle().fill(color).frame(width: size * 0.24, height: size * 0.24).shadow(color: color, radius: size * 0.1)
        }
        .frame(width: size, height: size)
    }
}

private struct SnapshotEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
    var homeReply: String?
}

private struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: Date(), snapshot: WidgetSnapshot()) }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        // The app asks for a redraw whenever something changes; otherwise every 30 minutes.
        completion(Timeline(entries: [entry()], policy: .after(Date().addingTimeInterval(30 * 60))))
    }

    private func entry() -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: WidgetSnapshot.load(),
                      homeReply: UserDefaults(suiteName: SharedPairing.group)?.string(forKey: "widget.homeReply"))
    }
}

private extension View {
    func hudBackground() -> some View {
        containerBackground(for: .widget) { Look.navy }
            .environment(\.colorScheme, .dark)
    }
}

// MARK: - Joey's core (tap to talk)

struct CoreWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JoeyCore", provider: SnapshotProvider()) { entry in
            CoreWidgetView(entry: entry)
        }
        .configurationDisplayName("Talk to Joey")
        .description("Joey's core. Tap it and Joey opens, already listening.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

private struct CoreWidgetView: View {
    var entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .accessoryCircular {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "circle.hexagongrid.circle.fill").font(.title)
                }
                .containerBackground(for: .widget) { Color.clear }
            } else {
                VStack(spacing: 8) {
                    StillCore(mode: entry.snapshot.joey, size: 84)
                    Text("JOEY · \(Look.word(entry.snapshot.joey).uppercased())")
                        .font(Look.mono)
                        .foregroundStyle(Look.color(entry.snapshot.joey))
                }
                .hudBackground()
            }
        }
        .widgetURL(JoeyRequest.talkURL)
    }
}

// MARK: - Today

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JoeyToday", provider: SnapshotProvider()) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName("Today")
        .description("Your next event, what's due and the habits left.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

private struct TodayWidgetView: View {
    var entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let s = entry.snapshot
        if family == .accessoryRectangular {
            VStack(alignment: .leading, spacing: 1) {
                if let event = s.nextEvent, let start = s.nextEventStart {
                    Text("\(start.formatted(date: .omitted, time: .shortened)) \(event)").font(.headline).lineLimit(1)
                }
                Text("\(s.tasksLeft) due · \(s.habitsLeft) habits left").font(.caption)
            }
            .containerBackground(for: .widget) { Color.clear }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("TODAY").font(Look.mono).foregroundStyle(Look.cyan)
                if let event = s.nextEvent, let start = s.nextEventStart {
                    HStack(spacing: 6) {
                        Text(start.formatted(date: .omitted, time: .shortened)).font(.caption.monospacedDigit()).foregroundStyle(Look.cyan)
                        Text(event).font(.caption.weight(.semibold)).lineLimit(1)
                    }
                }
                HStack(spacing: 12) {
                    stat("\(s.tasksLeft)", "due")
                    stat(s.habitsTotal == 0 ? "–" : "\(s.habitsLeft)", "habits left")
                }
                if family == .systemMedium {
                    ForEach(s.tasks.prefix(3), id: \.self) { task in
                        Label(task, systemImage: "circle").font(.caption).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .hudBackground()
            .widgetURL(URL(string: "lifedashboard-phone://today"))
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label.uppercased()).font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Weather and Home

struct WeatherHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JoeyWeatherHome", provider: SnapshotProvider()) { entry in
            WeatherHomeView(entry: entry)
        }
        .configurationDisplayName("Weather and Home")
        .description("The temperature and up to four Google Home buttons (pick them in the app: Settings, Account).")
        .supportedFamilies([.systemMedium])
    }
}

private struct WeatherHomeView: View {
    var entry: SnapshotEntry

    var body: some View {
        let s = entry.snapshot
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text((s.city ?? "WEATHER").uppercased()).font(Look.mono).foregroundStyle(Look.cyan).lineLimit(1)
                if let temperature = s.temperature {
                    HStack(spacing: 6) {
                        Image(systemName: s.weatherSymbol ?? "cloud.fill").symbolRenderingMode(.multicolor)
                        Text("\(Int(temperature.rounded()))°").font(.system(size: 34, weight: .semibold, design: .rounded))
                    }
                    Text(s.weatherSummary ?? "").font(.caption).foregroundStyle(.secondary)
                    if let high = s.high, let low = s.low {
                        Text("H \(Int(high.rounded()))° L \(Int(low.rounded()))°").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Open the app once to fill this in.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 6) {
                if s.homeButtons.isEmpty {
                    Text("Pick Google Home buttons in the app: Settings, Account.").font(.caption2).foregroundStyle(.secondary)
                }
                ForEach(s.homeButtons.prefix(4)) { button in
                    Button(intent: GoogleHomeButtonIntent(command: button.command)) {
                        Label(button.title, systemImage: button.symbol)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .tint(Look.cyan)
                }
                if let reply = entry.homeReply, !s.homeButtons.isEmpty {
                    Text(reply).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .hudBackground()
    }
}

// MARK: - The Mac

private struct MacEntry: TimelineEntry {
    var date: Date
    var name: String
    var state: String
    var away: Bool?
    var joey: String?
    var printer: String?
    var percent: Int?
}

private struct MacProvider: TimelineProvider {
    func placeholder(in context: Context) -> MacEntry { MacEntry(date: Date(), name: "Mac", state: "connected") }

    func getSnapshot(in context: Context, completion: @escaping (MacEntry) -> Void) {
        completion(fromSnapshot())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MacEntry>) -> Void) {
        Task {
            let entry = await live() ?? fromSnapshot()
            completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
        }
    }

    private func fromSnapshot() -> MacEntry {
        let s = WidgetSnapshot.load()
        return MacEntry(date: s.updated, name: s.macName ?? "Mac", state: s.mac, away: s.macAway, joey: s.macJoey,
                        printer: s.printer, percent: s.printerPercent)
    }

    /// Asks the Mac directly (the same sealed link as the app; a few seconds at most).
    private func live() async -> MacEntry? {
        guard let pairing = SharedPairing.load() else { return nil }
        let session = LinkSession(endpoint: pairing.endpoint, key: pairing.key, transport: URLSessionTransport(), preferredHost: pairing.host)
        guard let tapValue = try? await session.call("tapin.get", [:], timeout: 5),
              let tap = try? tapValue.decode(TapInDTO.self) else {
            return MacEntry(date: Date(), name: pairing.endpoint.macName, state: "unreachable")
        }
        let joey = (try? await session.call("joey.state", [:], timeout: 4)).flatMap { try? $0.decode(JoeyStateDTO.self) }
        let printer = (try? await session.call("printer.get", [:], timeout: 4)).flatMap { try? $0.decode(PrinterDTO.self) }
        return MacEntry(date: Date(), name: pairing.endpoint.macName, state: "connected", away: tap.away, joey: joey?.state,
                        printer: printer?.setUp == true ? (printer?.busy == true ? (printer?.job ?? printer?.state) : printer?.state) : nil,
                        percent: printer?.busy == true ? printer?.percent : nil)
    }
}

struct MacWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JoeyMac", provider: MacProvider()) { entry in
            MacWidgetView(entry: entry)
        }
        .configurationDisplayName("Mac status")
        .description("Whether your Mac is reachable or Away, what Joey's doing there, and the printer.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct MacWidgetView: View {
    var entry: MacEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.name.uppercased()).font(Look.mono).foregroundStyle(Look.cyan).lineLimit(1)
            HStack(spacing: 6) {
                Circle().fill(dot).frame(width: 8, height: 8)
                Text(status).font(.headline)
            }
            if let joey = entry.joey {
                HStack(spacing: 6) {
                    StillCore(mode: joey, size: 22)
                    Text("Joey: \(Look.word(joey))").font(.caption)
                }
            }
            if let printer = entry.printer {
                VStack(alignment: .leading, spacing: 3) {
                    Text(printer).font(.caption).lineLimit(1)
                    if let percent = entry.percent {
                        ProgressView(value: Double(percent), total: 100).tint(Look.cyan)
                    }
                }
            }
            Spacer(minLength: 0)
            Text(entry.date, style: .relative).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hudBackground()
    }

    private var status: String {
        switch entry.state {
        case "connected": return entry.away == true ? "Away" : "Online"
        case "notPaired": return "Not paired"
        default: return "Out of reach"
        }
    }

    private var dot: Color {
        switch entry.state {
        case "connected": return entry.away == true ? Look.amber : Look.green
        case "notPaired": return .gray
        default: return Look.coral
        }
    }
}

// MARK: - The usual timer (18 Dec, from the ideas list)

/// Starts one of Joey's timers on the Mac, straight from the widget (no app opening).
/// "usual" = the saved timer usually started around now.
struct StartMacTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Start a timer on the Mac"
    static let isDiscoverable = false

    @Parameter(title: "Timer") var name: String

    init() {}
    init(name: String) { self.name = name }

    func perform() async throws -> some IntentResult {
        if let pairing = SharedPairing.load() {
            let session = LinkSession(endpoint: pairing.endpoint, key: pairing.key, transport: URLSessionTransport(), preferredHost: pairing.host)
            _ = try? await session.call("timers.do", ["action": .string("start"), "name": .string(name)], timeout: 8)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "JoeyUsualTimer")
        return .result()
    }
}

private struct TimerEntry: TimelineEntry {
    var date: Date
    /// "ready" (a usual timer to start), "running", "idle" (nothing usual now) or "unreachable".
    var state: String
    var title = ""
    var length = ""
    var name = ""
    var ends: Date?
    var paused = false
}

private struct TimerProvider: TimelineProvider {
    func placeholder(in context: Context) -> TimerEntry { TimerEntry(date: Date(), state: "ready", title: "Pasta", length: "12m", name: "pasta") }

    func getSnapshot(in context: Context, completion: @escaping (TimerEntry) -> Void) {
        completion(placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TimerEntry>) -> Void) {
        Task {
            let entry = await live()
            // While one runs, look again just after it rings; otherwise every 15 minutes (the usual changes with the time).
            let next = entry.ends.map { $0.addingTimeInterval(5) } ?? Date().addingTimeInterval(15 * 60)
            completion(Timeline(entries: [entry], policy: .after(min(next, Date().addingTimeInterval(15 * 60)))))
        }
    }

    private func live() async -> TimerEntry {
        guard let pairing = SharedPairing.load() else { return TimerEntry(date: Date(), state: "unreachable") }
        let session = LinkSession(endpoint: pairing.endpoint, key: pairing.key, transport: URLSessionTransport(), preferredHost: pairing.host)
        guard let value = try? await session.call("timers.get", [:], timeout: 6),
              let timers = try? value.decode(TimersDTO.self), timers.on else {
            return TimerEntry(date: Date(), state: "unreachable")
        }
        if let running = timers.running.min(by: { $0.ends < $1.ends }) {
            return TimerEntry(date: Date(), state: "running", title: running.title, ends: Date(timeIntervalSince1970: running.ends),
                              paused: running.paused)
        }
        if let id = timers.usual, let saved = timers.saved.first(where: { $0.id == id }) {
            return TimerEntry(date: Date(), state: "ready", title: saved.name, length: Self.length(saved.seconds), name: saved.id)
        }
        return TimerEntry(date: Date(), state: "idle")
    }

    static func length(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total)s" }
        let hours = total / 3600, minutes = (total % 3600) / 60
        if hours == 0 { return "\(minutes)m" }
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
    }
}

struct UsualTimerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JoeyUsualTimer", provider: TimerProvider()) { entry in
            UsualTimerView(entry: entry)
        }
        .configurationDisplayName("Usual timer")
        .description("The timer you usually start around now (\u{201C}Pasta 12m\u{201D}): one tap starts it on the Mac. Shows the time left while one runs.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .systemSmall])
    }
}

private struct UsualTimerView: View {
    var entry: TimerEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if entry.state == "ready" {
                Button(intent: StartMacTimerIntent(name: entry.name)) { content }
                    .buttonStyle(.plain)
            } else {
                content
            }
        }
        .containerBackground(for: .widget) { family == .systemSmall ? Look.navy : Color.clear }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: entry.state == "running" ? "timer.circle.fill" : "timer").font(.system(size: 13))
                    Text(top).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                    Group {
                        if entry.state == "ready" { Text(entry.length) } else { bottomText }
                    }
                    .font(.system(size: 11, weight: .bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(4)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(entry.state == "running" ? "Timer on the Mac" : "Usual timer", systemImage: "timer").font(.caption2)
                Text(top).font(.headline).lineLimit(1)
                bottomText.font(.caption.monospacedDigit()).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 6) {
                Text("USUAL TIMER").font(Look.mono).foregroundStyle(Look.amber)
                Spacer(minLength: 0)
                Image(systemName: entry.state == "running" ? "timer.circle.fill" : "timer")
                    .font(.system(size: 28)).foregroundStyle(entry.state == "ready" || entry.state == "running" ? Look.amber : .secondary)
                Text(top).font(.headline).lineLimit(1)
                bottomText.font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.colorScheme, .dark)
        }
    }

    private var top: String {
        switch entry.state {
        case "ready", "running": return entry.title
        case "idle": return "Nothing usual"
        default: return "Mac out of reach"
        }
    }

    @ViewBuilder
    private var bottomText: some View {
        if entry.state == "running", let ends = entry.ends, !entry.paused {
            Text(timerInterval: Date()...max(Date(), ends), countsDown: true)
        } else if entry.state == "running" {
            Text("Paused")
        } else if entry.state == "ready" {
            Text("Tap to start \u{00B7} \(entry.length)")
        } else {
            Text(entry.state == "idle" ? "right now" : "Try again soon")
        }
    }
}

// MARK: - Mac timer Live Activity

struct MacTimerActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MacTimerAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: context.state.paused ? "pause.circle.fill" : "timer")
                    .font(.system(size: 30))
                    .foregroundStyle(Look.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.title.uppercased()).font(Look.mono).foregroundStyle(Look.amber)
                    Text(context.isStale ? "Done" : context.state.paused ? "Paused" : "On the Mac")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                countdown(context.state, stale: context.isStale)
                    .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 140, alignment: .trailing)
            }
            .padding(14)
            .activityBackgroundTint(Look.navy)
            .activitySystemActionForegroundColor(Look.amber)
            .environment(\.colorScheme, .dark)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.title, systemImage: "timer").font(.headline).foregroundStyle(Look.amber).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    countdown(context.state, stale: context.isStale)
                        .font(.title2.monospacedDigit()).multilineTextAlignment(.trailing).frame(maxWidth: 110)
                }
            } compactLeading: {
                Image(systemName: context.state.paused ? "pause.fill" : "timer").foregroundStyle(Look.amber)
            } compactTrailing: {
                countdown(context.state, stale: context.isStale)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 52)
                    .foregroundStyle(Look.amber)
            } minimal: {
                Image(systemName: "timer").foregroundStyle(Look.amber)
            }
        }
    }

    @ViewBuilder
    private func countdown(_ state: MacTimerAttributes.ContentState, stale: Bool) -> some View {
        if stale {
            Text("0:00")
        } else if state.paused {
            Text(Duration.seconds(max(0, state.left)).formatted(.time(pattern: state.left >= 3600 ? .hourMinuteSecond : .minuteSecond)))
        } else {
            Text(timerInterval: Date()...max(Date(), state.ends), countsDown: true)
        }
    }
}

// MARK: - Live Activity

struct JoeyLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: JoeyActivityAttributes.self) { context in
            HStack(spacing: 12) {
                StillCore(mode: context.state.mode, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("JOEY · \(Look.word(context.state.mode).uppercased())").font(Look.mono).foregroundStyle(Look.color(context.state.mode))
                    Text(context.state.line).font(.subheadline).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .activityBackgroundTint(Look.navy)
            .activitySystemActionForegroundColor(Look.cyan)
            .environment(\.colorScheme, .dark)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    StillCore(mode: context.state.mode, size: 40)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(Look.word(context.state.mode)).font(Look.mono).foregroundStyle(Look.color(context.state.mode))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.line).font(.caption).lineLimit(2)
                }
            } compactLeading: {
                StillCore(mode: context.state.mode, size: 20)
            } compactTrailing: {
                Text(Look.word(context.state.mode)).font(.system(size: 11, weight: .semibold)).foregroundStyle(Look.color(context.state.mode))
            } minimal: {
                StillCore(mode: context.state.mode, size: 20)
            }
            .widgetURL(URL(string: "lifedashboard-phone://joey"))
            .keylineTint(Look.color(context.state.mode))
        }
    }
}

// MARK: - Control Center, Lock Screen and Action Button

@available(iOS 18.0, *)
struct AddTaskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.example.LifeDashboardPhone.addTask") {
            ControlWidgetButton(action: AddTaskIntent()) {
                Label("Add a task", systemImage: "plus.circle.fill")
            }
        }
        .displayName("Add a task")
        .description("Opens Life Dashboard on Today with the keyboard up, ready to type a task.")
    }
}

@available(iOS 18.0, *)
struct TalkControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.example.LifeDashboardPhone.talk") {
            ControlWidgetButton(action: TalkToJoeyIntent()) {
                Label("Talk to Joey", systemImage: "circle.hexagongrid.circle.fill")
            }
        }
        .displayName("Talk to Joey")
        .description("Opens Life Dashboard on Joey, already listening. Also works on the Action Button.")
    }
}

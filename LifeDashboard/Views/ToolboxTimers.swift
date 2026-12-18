import SwiftUI
import AppKit

// Toolbox: timers and clocks. Interval timer, alarms, countdowns, kitchen timers, stopwatch,
// chess clock, metronome, big clock and today's focus sessions. All offline.

// MARK: - Interval timer

@MainActor
final class IntervalTimer: ObservableObject {
    static let shared = IntervalTimer()

    struct Preset: Codable, Hashable, Identifiable {
        var id: String { name }
        var name: String
        var work: Int
        var rest: Int
        var rounds: Int
    }

    static let presets: [Preset] = [
        Preset(name: "Tabata", work: 20, rest: 10, rounds: 8),
        Preset(name: "30 / 30", work: 30, rest: 30, rounds: 10),
        Preset(name: "40 / 20", work: 40, rest: 20, rounds: 8),
        Preset(name: "Every minute", work: 60, rest: 0, rounds: 10),
        Preset(name: "Plank", work: 60, rest: 20, rounds: 3),
        Preset(name: "Stretch", work: 45, rest: 15, rounds: 6),
        Preset(name: "Study sprints", work: 25 * 60, rest: 5 * 60, rounds: 4),
    ]

    enum Phase: String { case idle, getReady, work, rest, done }

    @Published var work = UserDefaults.standard.object(forKey: "toolbox.interval.work") as? Int ?? 20 { didSet { save() } }
    @Published var rest = UserDefaults.standard.object(forKey: "toolbox.interval.rest") as? Int ?? 10 { didSet { save() } }
    @Published var rounds = UserDefaults.standard.object(forKey: "toolbox.interval.rounds") as? Int ?? 8 { didSet { save() } }
    @Published var beeps = UserDefaults.standard.object(forKey: "toolbox.interval.beeps") as? Bool ?? true { didSet { save() } }
    @Published var speak = UserDefaults.standard.object(forKey: "toolbox.interval.speak") as? Bool ?? false { didSet { save() } }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var round = 0
    @Published private(set) var phaseEnds = Date()
    @Published private(set) var phaseLength: TimeInterval = 1
    @Published private(set) var pausedLeft: TimeInterval?
    private var ticker: Timer?
    private var lastWhole = -1
    private let voice = NSSpeechSynthesizer()

    var isRunning: Bool { phase != .idle && phase != .done }
    var isPaused: Bool { pausedLeft != nil }

    private func save() {
        let d = UserDefaults.standard
        d.set(work, forKey: "toolbox.interval.work"); d.set(rest, forKey: "toolbox.interval.rest")
        d.set(rounds, forKey: "toolbox.interval.rounds"); d.set(beeps, forKey: "toolbox.interval.beeps")
        d.set(speak, forKey: "toolbox.interval.speak")
    }

    func use(_ preset: Preset) { work = preset.work; rest = preset.rest; rounds = preset.rounds }

    func left(_ now: Date = Date()) -> TimeInterval {
        pausedLeft ?? max(0, phaseEnds.timeIntervalSince(now))
    }

    var totalSeconds: Int { work * rounds + rest * max(0, rounds - 1) }

    func start() {
        stop()
        round = 1
        begin(.getReady, seconds: 5)
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in IntervalTimer.shared.tick() }
        }
    }

    func pauseOrResume() {
        if let left = pausedLeft {
            phaseEnds = Date().addingTimeInterval(left)
            pausedLeft = nil
        } else if isRunning {
            pausedLeft = left()
        }
    }

    func skip() { if isRunning { advance() } }

    func stop() {
        ticker?.invalidate(); ticker = nil
        phase = .idle; round = 0; pausedLeft = nil
    }

    private func begin(_ next: Phase, seconds: Int) {
        phase = next
        phaseLength = TimeInterval(max(1, seconds))
        phaseEnds = Date().addingTimeInterval(phaseLength)
        lastWhole = -1
        if beeps { ToolSound.play(next == .work ? "Hero" : (next == .done ? "Glass" : "Pop")) }
        if speak {
            switch next {
            case .work: voice.startSpeaking("Go. Round \(round)")
            case .rest: voice.startSpeaking("Rest")
            case .done: voice.startSpeaking("Done. Well done.")
            default: break
            }
        }
    }

    private func tick() {
        guard isRunning, pausedLeft == nil else { return }
        let left = self.left()
        let whole = Int(left.rounded(.up))
        if whole != lastWhole {
            lastWhole = whole
            if beeps && (1...3).contains(whole) { ToolSound.play("Tink") }
        }
        if left <= 0 { advance() }
    }

    private func advance() {
        switch phase {
        case .getReady:
            begin(.work, seconds: work)
        case .work:
            if round >= rounds { finish() }
            else if rest > 0 { begin(.rest, seconds: rest) }
            else { round += 1; begin(.work, seconds: work) }
        case .rest:
            round += 1
            begin(.work, seconds: work)
        default: break
        }
    }

    private func finish() {
        ticker?.invalidate(); ticker = nil
        begin(.done, seconds: 1)
        pausedLeft = nil
    }

    var phaseTitle: String {
        switch phase {
        case .idle: return "Ready"
        case .getReady: return "Get ready"
        case .work: return "Work"
        case .rest: return "Rest"
        case .done: return "Done!"
        }
    }

    var phaseColor: Color {
        switch phase {
        case .work: return Theme.good
        case .rest: return Theme.seriesA
        case .getReady: return Theme.ember
        default: return Theme.accent
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct IntervalTimerView: View {
    @ObservedObject private var t = IntervalTimer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Surface {
                TimelineView(.periodic(from: .now, by: 0.1)) { context in
                    let left = t.left(context.date)
                    VStack(spacing: 12) {
                        ZStack {
                            ProgressRing(progress: t.isRunning ? 1 - left / t.phaseLength : 0, color: t.phaseColor, lineWidth: 12)
                                .frame(width: 200, height: 200)
                            VStack(spacing: 2) {
                                Text(t.phaseTitle).font(.title3.weight(.semibold)).foregroundStyle(t.phaseColor)
                                Text(t.isRunning ? IntervalTimer.clock(left) : IntervalTimer.clock(TimeInterval(t.work)))
                                    .font(.system(size: 44, weight: .semibold, design: .rounded)).monospacedDigit()
                                if t.isRunning {
                                    Text("Round \(t.round) of \(t.rounds)").font(.callout).foregroundStyle(.secondary)
                                }
                            }
                        }
                        HStack(spacing: 10) {
                            if t.isRunning {
                                Button(t.isPaused ? "Resume" : "Pause") { t.pauseOrResume() }
                                    .keyboardShortcut(.space, modifiers: [])
                                Button("Skip") { t.skip() }
                                Button("Stop", role: .destructive) { t.stop() }
                            } else {
                                Button {
                                    t.start()
                                } label: {
                                    Label("Start", systemImage: "play.fill").frame(minWidth: 90)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Theme.accent)
                                .keyboardShortcut(.space, modifiers: [])
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Panel("Rounds") {
                VStack(alignment: .leading, spacing: 10) {
                    Stepper("Work: \(IntervalTimer.clock(TimeInterval(t.work)))", value: $t.work, in: 5...3600, step: 5)
                    Stepper("Rest: \(IntervalTimer.clock(TimeInterval(t.rest)))", value: $t.rest, in: 0...1800, step: 5)
                    Stepper("Rounds: \(t.rounds)", value: $t.rounds, in: 1...50)
                    Text("Total \(IntervalTimer.clock(TimeInterval(t.totalSeconds)))").font(.callout).foregroundStyle(.secondary)
                    Toggle("Beep at each change and for the last three seconds", isOn: $t.beeps)
                    Toggle("Say \"Go\" and \"Rest\" out loud", isOn: $t.speak)
                }
                .disabled(t.isRunning)
            }
            Panel("Presets") {
                FlowRow(spacing: 8) {
                    ForEach(IntervalTimer.presets) { p in
                        Button {
                            t.use(p)
                        } label: {
                            VStack(spacing: 1) {
                                Text(p.name).font(.callout.weight(.medium))
                                Text("\(IntervalTimer.clock(TimeInterval(p.work))) / \(IntervalTimer.clock(TimeInterval(p.rest))) × \(p.rounds)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 4)
                        }
                        .disabled(t.isRunning)
                    }
                }
            }
        }
    }
}

/// Lays buttons out in rows that wrap.
struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            widest = max(widest, x)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(width, widest), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Alarms

@MainActor
final class AlarmClock: ObservableObject {
    static let shared = AlarmClock()
    private static let key = "toolbox.alarms"

    struct Alarm: Codable, Identifiable, Hashable {
        var id = UUID()
        var hour: Int
        var minute: Int
        var label: String
        /// Weekdays it rings on (1 = Sunday … 7 = Saturday). Empty = once.
        var days: [Int]
        var isOn: Bool = true
        var sound: String = "Glass"
    }

    @Published var alarms: [Alarm] = ToolSaved.load(key, as: [Alarm].self) ?? [] {
        didSet { ToolSaved.save(alarms, Self.key) }
    }
    @Published private(set) var ringing: Alarm?
    private var ticker: Timer?
    private var lastFired: [UUID: String] = [:]
    private var ringTimer: Timer?
    private var snoozed: [(Alarm, Date)] = []
    private var lastChime = -1
    static let chimeKey = "toolbox.chime"

    static let sounds = ["Glass", "Hero", "Ping", "Submarine", "Funk", "Purr", "Sosumi", "Blow"]

    /// Started at launch; checks every 10 seconds.
    func start() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
            Task { @MainActor in AlarmClock.shared.check() }
        }
    }

    func add(hour: Int, minute: Int, label: String, days: [Int]) {
        alarms.append(Alarm(hour: hour, minute: minute, label: label, days: days))
        alarms.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }

    func next(after now: Date = Date()) -> (Alarm, Date)? {
        alarms.filter(\.isOn).compactMap { a in nextDate(a, after: now).map { (a, $0) } }.min { $0.1 < $1.1 }
    }

    func nextDate(_ a: Alarm, after now: Date) -> Date? {
        let cal = Calendar.current
        for offset in 0..<8 {
            guard let day = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now)),
                  let at = cal.date(bySettingHour: a.hour, minute: a.minute, second: 0, of: day) else { continue }
            if at <= now { continue }
            if a.days.isEmpty || a.days.contains(cal.component(.weekday, from: at)) { return at }
        }
        return nil
    }

    private func check() {
        let now = Date()
        let cal = Calendar.current
        let stamp = "\(cal.component(.day, from: now))-\(cal.component(.hour, from: now))-\(cal.component(.minute, from: now))"
        for (i, a) in alarms.enumerated() where a.isOn {
            guard cal.component(.hour, from: now) == a.hour, cal.component(.minute, from: now) == a.minute else { continue }
            if !a.days.isEmpty && !a.days.contains(cal.component(.weekday, from: now)) { continue }
            if lastFired[a.id] == stamp { continue }
            lastFired[a.id] = stamp
            if a.days.isEmpty { alarms[i].isOn = false }
            ring(a)
        }
        // A soft chime on the hour, when switched on (toolbox.chime, off), between 8 am and 10 pm.
        if UserDefaults.standard.bool(forKey: Self.chimeKey), cal.component(.minute, from: now) == 0,
           (8...22).contains(cal.component(.hour, from: now)), lastChime != cal.component(.hour, from: now),
           TapIn.shared.state != .away {
            lastChime = cal.component(.hour, from: now)
            ToolSound.play("Ping")
        }
        let due = snoozed.filter { $0.1 <= now }
        snoozed.removeAll { $0.1 <= now }
        for (a, _) in due { ring(a) }
    }

    func ring(_ a: Alarm) {
        // Not while Tap In is Away: nobody's at the Mac to hear it.
        guard TapIn.shared.state != .away else { return }
        ringing = a
        AlarmRingPanel.show()
        var count = 0
        ringTimer?.invalidate()
        ToolSound.play(a.sound)
        ringTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { timer in
            Task { @MainActor in
                count += 1
                if count > 48 { AlarmClock.shared.stopRinging(); return }
                ToolSound.play(a.sound)
            }
        }
    }

    func stopRinging() {
        ringTimer?.invalidate(); ringTimer = nil
        ringing = nil
        AlarmRingPanel.close()
    }

    func snooze(minutes: Int = 9) {
        if let a = ringing { snoozed.append((a, Date().addingTimeInterval(TimeInterval(minutes * 60)))) }
        stopRinging()
    }

    static func timeText(_ a: Alarm) -> String {
        var c = DateComponents(); c.hour = a.hour; c.minute = a.minute
        let date = Calendar.current.date(from: c) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    static func daysText(_ days: [Int]) -> String {
        if days.isEmpty { return "Once" }
        let set = Set(days)
        if set.count == 7 { return "Every day" }
        if set == [2, 3, 4, 5, 6] { return "Weekdays" }
        if set == [1, 7] { return "Weekends" }
        let names = Calendar.current.shortWeekdaySymbols
        return days.sorted().map { names[$0 - 1] }.joined(separator: " ")
    }
}

@MainActor
enum AlarmRingPanel {
    private static var panel: NSPanel?

    static func show() {
        close()
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 220),
                        styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = NSHostingView(rootView: AlarmRingView())
        p.center()
        p.orderFrontRegardless()
        panel = p
    }

    static func close() { panel?.close(); panel = nil }
}

private struct AlarmRingView: View {
    @ObservedObject private var clock = AlarmClock.shared

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "alarm.waves.left.and.right.fill").font(.system(size: 40)).foregroundStyle(Theme.ember)
                .symbolEffect(.pulse)
            Text(clock.ringing?.label.isEmpty == false ? clock.ringing!.label : "Alarm").font(.title2.weight(.semibold))
            Text(Date().formatted(date: .omitted, time: .shortened)).font(.title3).foregroundStyle(.secondary)
            HStack {
                Button("Snooze 9 min") { clock.snooze() }
                Button("Stop") { clock.stopRinging() }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 340, height: 220)
    }
}

struct AlarmsView: View {
    @ObservedObject private var clock = AlarmClock.shared
    @State private var time = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var label = ""
    @State private var days: Set<Int> = []
    @AppStorage(AlarmClock.chimeKey) private var chime = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let (a, at) = clock.next() {
                Surface {
                    HStack {
                        SymbolBadge(symbol: "alarm.fill", color: Theme.ember, size: 40)
                        VStack(alignment: .leading) {
                            Text("Next: \(AlarmClock.timeText(a))\(a.label.isEmpty ? "" : " · \(a.label)")").font(.headline)
                            Text("In \(at.timeIntervalSinceNow.formattedDuration)").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Panel("New alarm") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute).labelsHidden()
                        TextField("Label (optional)", text: $label).textFieldStyle(.roundedBorder)
                    }
                    HStack(spacing: 4) {
                        ForEach(1...7, id: \.self) { day in
                            let on = days.contains(day)
                            Button(Calendar.current.veryShortWeekdaySymbols[day - 1]) {
                                if on { days.remove(day) } else { days.insert(day) }
                            }
                            .buttonStyle(.bordered)
                            .tint(on ? Theme.accent : .secondary)
                        }
                        Spacer()
                        Button("Weekdays") { days = [2, 3, 4, 5, 6] }.buttonStyle(.link)
                        Button("Every day") { days = Set(1...7) }.buttonStyle(.link)
                    }
                    Button {
                        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
                        clock.add(hour: c.hour ?? 7, minute: c.minute ?? 0, label: label, days: days.sorted())
                        label = ""
                    } label: { Label("Add Alarm", systemImage: "plus") }
                    Toggle("A soft chime on the hour, 8 am to 10 pm", isOn: $chime)
                    Text("Alarms ring with a sound and a small window while Life Dashboard is open and you're tapped in.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Panel("Alarms") {
                if clock.alarms.isEmpty {
                    EmptyHint(symbol: "alarm", title: "No alarms", message: "Add one above.")
                } else {
                    VStack(spacing: 8) {
                        ForEach($clock.alarms) { $a in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(AlarmClock.timeText(a)).font(.title2.weight(.semibold)).monospacedDigit()
                                    Text([a.label, AlarmClock.daysText(a.days)].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Picker("Sound", selection: $a.sound) {
                                    ForEach(AlarmClock.sounds, id: \.self) { Text($0).tag($0) }
                                }
                                .labelsHidden().frame(width: 110)
                                .onChange(of: a.sound) { _, s in ToolSound.play(s) }
                                Toggle("", isOn: $a.isOn).toggleStyle(.switch).labelsHidden()
                                Button {
                                    clock.alarms.removeAll { $0.id == a.id }
                                } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                            }
                            .opacity(a.isOn ? 1 : 0.5)
                            Divider()
                        }
                    }
                }
            }
        }
    }
}

extension TimeInterval {
    /// "2 h 5 min", "12 min", "40 s".
    var formattedDuration: String {
        let s = Int(self)
        if s >= 86400 { return "\(s / 86400) d \((s % 86400) / 3600) h" }
        if s >= 3600 { return "\(s / 3600) h \((s % 3600) / 60) min" }
        if s >= 60 { return "\(s / 60) min" }
        return "\(max(0, s)) s"
    }
}

// MARK: - Countdowns

@MainActor
final class Countdowns: ObservableObject {
    static let shared = Countdowns()
    private static let key = "toolbox.countdowns"
    static let pinnedKey = "toolbox.countdowns.pinned"

    struct Item: Codable, Identifiable, Hashable {
        var id = UUID()
        var title: String
        var date: Date
        var symbol: String = "star.fill"
        var created = Date()
    }

    @Published var items: [Item] = ToolSaved.load(key, as: [Item].self) ?? [] {
        didSet { ToolSaved.save(items, Self.key) }
    }
    @Published var pinned: String = UserDefaults.standard.string(forKey: pinnedKey) ?? "" {
        didSet { UserDefaults.standard.set(pinned, forKey: Self.pinnedKey) }
    }

    var pinnedItem: Item? { items.first { $0.id.uuidString == pinned } }

    static func days(until date: Date, from now: Date = Date()) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: date)).day ?? 0
    }

    static func phrase(_ item: Item, now: Date = Date()) -> String {
        let d = days(until: item.date, from: now)
        switch d {
        case 0: return "Today!"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case ..<0: return "\(-d) days ago"
        default: return "\(d) days"
        }
    }

    /// Christmas, New Year and the like, to add with one click.
    static func suggestions(now: Date = Date()) -> [Item] {
        let cal = Calendar.current
        let y = cal.component(.year, from: now)
        func next(_ month: Int, _ day: Int) -> Date {
            let d = cal.date(from: DateComponents(year: y, month: month, day: day)) ?? now
            return d < cal.startOfDay(for: now) ? (cal.date(byAdding: .year, value: 1, to: d) ?? d) : d
        }
        return [
            Item(title: "Christmas", date: next(12, 25), symbol: "gift.fill"),
            Item(title: "New Year", date: next(1, 1), symbol: "sparkles"),
            Item(title: "Australia Day", date: next(1, 26), symbol: "flag.fill"),
            Item(title: "Halloween", date: next(10, 31), symbol: "moon.stars.fill"),
            Item(title: "Valentine's Day", date: next(2, 14), symbol: "heart.fill"),
        ]
    }
}

struct CountdownsView: View {
    @ObservedObject private var c = Countdowns.shared
    @State private var title = ""
    @State private var date = Date().addingTimeInterval(7 * 86400)
    @State private var symbol = "star.fill"
    @State private var showPast = false

    private let symbols = ["star.fill", "gift.fill", "airplane", "birthday.cake.fill", "heart.fill", "party.popper.fill", "graduationcap.fill", "beach.umbrella.fill", "music.note", "trophy.fill"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let shown = c.items.filter { showPast || Countdowns.days(until: $0.date) >= 0 }.sorted { $0.date < $1.date }
            if shown.isEmpty {
                Surface { EmptyHint(symbol: "calendar.badge.clock", title: "Nothing to count down to yet", message: "Add something you're looking forward to.") }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                    ForEach(shown) { item in
                        Surface(padding: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: item.symbol).foregroundStyle(Theme.accent)
                                    Text(item.title).font(.headline).lineLimit(1)
                                    Spacer()
                                    if c.pinned == item.id.uuidString {
                                        Image(systemName: "pin.fill").foregroundStyle(Theme.ember).help("Shown in the menu bar panel")
                                    }
                                }
                                let d = Countdowns.days(until: item.date)
                                Text(d > 1 ? "\(d)" : Countdowns.phrase(item))
                                    .font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                                Text(d > 1 ? "days · \(item.date.formatted(date: .abbreviated, time: .omitted))" : item.date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption).foregroundStyle(.secondary)
                                let total = item.date.timeIntervalSince(item.created)
                                if total > 0 && d >= 0 {
                                    ProgressBar(progress: min(1, max(0, Date().timeIntervalSince(item.created) / total)), color: Theme.accent)
                                }
                            }
                        }
                        .contextMenu {
                            Button(c.pinned == item.id.uuidString ? "Unpin from the Menu Bar Panel" : "Pin to the Menu Bar Panel") {
                                c.pinned = c.pinned == item.id.uuidString ? "" : item.id.uuidString
                            }
                            Button("Copy") { Paste.copy("\(item.title): \(Countdowns.phrase(item))") }
                            Button("Delete", role: .destructive) { c.items.removeAll { $0.id == item.id } }
                        }
                    }
                }
                Toggle("Show past ones", isOn: $showPast).font(.callout)
                Text("Right-click a countdown to pin it to the menu bar panel.").font(.caption).foregroundStyle(.secondary)
            }
            Panel("Add a countdown") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField("What's happening?", text: $title).textFieldStyle(.roundedBorder)
                        DatePicker("", selection: $date, displayedComponents: .date).labelsHidden()
                    }
                    HStack(spacing: 6) {
                        ForEach(symbols, id: \.self) { s in
                            Button { symbol = s } label: {
                                Image(systemName: s).frame(width: 22, height: 22)
                                    .foregroundStyle(symbol == s ? Theme.accent : .secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                        Spacer()
                        Button("Add") {
                            c.items.append(.init(title: title.isEmpty ? "Something" : title, date: date, symbol: symbol))
                            title = ""
                        }
                        .buttonStyle(.borderedProminent).tint(Theme.accent)
                    }
                    let ideas = Countdowns.suggestions().filter { s in !c.items.contains { $0.title == s.title } }
                    if !ideas.isEmpty {
                        HStack(spacing: 6) {
                            Text("Quick add:").font(.caption).foregroundStyle(.secondary)
                            ForEach(ideas) { s in
                                Button(s.title) { c.items.append(s) }.controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Kitchen timers (Joey's timers with presets)

struct KitchenTimersView: View {
    @ObservedObject private var timers = JoeyTimers.shared
    @State private var label = ""
    @State private var minutes = 10.0

    static let presets: [(String, String, Int)] = [
        ("Soft egg", "oval.fill", 6 * 60), ("Hard egg", "oval.fill", 10 * 60), ("Tea", "cup.and.saucer.fill", 4 * 60),
        ("Coffee plunger", "mug.fill", 4 * 60), ("Pasta", "fork.knife", 10 * 60), ("Rice", "takeoutbag.and.cup.and.straw.fill", 15 * 60),
        ("Pizza", "flame.fill", 12 * 60), ("Cookies", "circle.dotted", 11 * 60), ("Steak rest", "timer", 5 * 60),
        ("Toast", "square.fill", 3 * 60), ("Laundry", "washer.fill", 45 * 60), ("Nap", "bed.double.fill", 20 * 60),
        ("Face mask", "face.smiling", 15 * 60), ("Brush teeth", "mouth.fill", 2 * 60), ("Power break", "bolt.fill", 5 * 60),
        ("Parking", "car.fill", 60 * 60),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !timers.items.isEmpty {
                Panel("Running") {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        VStack(spacing: 8) {
                            ForEach(timers.items) { item in
                                // A paused timer keeps its time left (Services/JoeyTimerPause.swift).
                                let left = max(0, JoeyTimers.left(item, now: context.date))
                                HStack {
                                    ProgressRing(progress: 1 - left / max(1, item.length), color: Theme.ember, lineWidth: 4)
                                        .frame(width: 26, height: 26)
                                        .opacity(item.paused == nil ? 1 : 0.45)
                                    Text(item.label.isEmpty ? "Timer" : item.label.capitalized).font(.headline)
                                    if item.paused != nil {
                                        Text("Paused").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(IntervalTimer.clock(left)).font(.title3.weight(.semibold)).monospacedDigit()
                                        .foregroundStyle(item.paused == nil ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                                    JoeyTimerPauseButton(item: item)
                                    Button("+1 min") { timers.addTime(item, seconds: 60) }.controlSize(.small)
                                    Button {
                                        timers.cancel(item)
                                    } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
            }
            Panel("One click") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                    ForEach(Self.presets, id: \.0) { p in
                        Button {
                            _ = timers.add(label: p.0.lowercased(), seconds: TimeInterval(p.2))
                        } label: {
                            HStack {
                                Image(systemName: p.1).frame(width: 18)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(p.0).font(.callout.weight(.medium))
                                    Text("\(p.2 / 60) min").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(6)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            Panel("Your own") {
                HStack {
                    TextField("Label", text: $label).textFieldStyle(.roundedBorder).frame(maxWidth: 200)
                    Stepper("\(Int(minutes)) min", value: $minutes, in: 1...600)
                    Button("Start") {
                        _ = timers.add(label: label.lowercased(), seconds: minutes * 60)
                        label = ""
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                }
                Text("These are the same timers Joey sets, so they also show on Today and ring with a notification.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Stopwatch

struct StopwatchToolView: View {
    @ObservedObject private var watch = Stopwatch.shared

    private var lapTimes: [TimeInterval] {
        var out: [TimeInterval] = []
        var last: TimeInterval = 0
        for l in watch.laps { out.append(l - last); last = l }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Surface {
                TimelineView(.periodic(from: .now, by: 0.05)) { context in
                    VStack(spacing: 14) {
                        ToolBigReadout(value: Stopwatch.text(watch.elapsed(context.date)), size: 64)
                        HStack(spacing: 10) {
                            if watch.isRunning {
                                Button("Lap") { watch.lap() }.keyboardShortcut("l", modifiers: [])
                                Button("Stop") { watch.stop() }.keyboardShortcut(.space, modifiers: [])
                                    .buttonStyle(.borderedProminent).tint(Theme.warn)
                            } else {
                                Button("Reset") { watch.reset() }.disabled(watch.elapsed() == 0)
                                Button(watch.elapsed() > 0 ? "Carry On" : "Start") { watch.start() }
                                    .keyboardShortcut(.space, modifiers: [])
                                    .buttonStyle(.borderedProminent).tint(Theme.good)
                            }
                        }
                        Text("Space starts and stops · L for a lap").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            if !watch.laps.isEmpty {
                let times = lapTimes
                let best = times.min() ?? 0, worst = times.max() ?? 0
                Panel("Laps") {
                    VStack(spacing: 6) {
                        ForEach(Array(times.enumerated()).reversed(), id: \.offset) { i, t in
                            HStack {
                                Text("Lap \(i + 1)").foregroundStyle(.secondary)
                                Spacer()
                                Text(Stopwatch.text(t)).monospacedDigit()
                                    .foregroundStyle(times.count > 1 && t == best ? Theme.good : (times.count > 1 && t == worst ? Theme.warn : .primary))
                                Text(Stopwatch.text(watch.laps[i])).monospacedDigit().foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
                            }
                        }
                        Button("Copy Laps") {
                            Paste.copy(times.enumerated().map { "Lap \($0.offset + 1): \(Stopwatch.text($0.element))" }.joined(separator: "\n"))
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
        }
    }
}

// MARK: - Chess clock

@MainActor
final class ChessClock: ObservableObject {
    static let shared = ChessClock()
    @Published var minutes = 5 { didSet { if !started { reset() } } }
    @Published var increment = 3
    @Published private(set) var left: [TimeInterval] = [300, 300]
    @Published private(set) var turn: Int? = nil
    @Published private(set) var turnStarted = Date()
    @Published private(set) var moves = [0, 0]
    @Published private(set) var flagged: Int? = nil
    private var started = false
    private var ticker: Timer?

    func remaining(_ side: Int, _ now: Date = Date()) -> TimeInterval {
        turn == side ? max(0, left[side] - now.timeIntervalSince(turnStarted)) : left[side]
    }

    /// Player `side` pressed their clock: their time stops and the other's starts.
    func press(_ side: Int) {
        guard flagged == nil else { return }
        if turn == nil {
            started = true
            turn = 1 - side; turnStarted = Date(); tickOn(); ToolSound.play("Tink"); return
        }
        guard turn == side else { return }
        left[side] = remaining(side) + TimeInterval(increment)
        moves[side] += 1
        turn = 1 - side
        turnStarted = Date()
        ToolSound.play("Tink")
    }

    func pause() {
        guard let t = turn else { return }
        left[t] = remaining(t); turn = nil
    }

    func reset() {
        ticker?.invalidate(); ticker = nil
        left = [TimeInterval(minutes * 60), TimeInterval(minutes * 60)]
        turn = nil; moves = [0, 0]; flagged = nil; started = false
    }

    private func tickOn() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            Task { @MainActor in
                let c = ChessClock.shared
                if let t = c.turn, c.remaining(t) <= 0 {
                    c.left[t] = 0; c.flagged = t; c.turn = nil
                    ToolSound.play("Sosumi")
                }
            }
        }
    }
}

struct ChessClockView: View {
    @ObservedObject private var c = ChessClock.shared

    var body: some View {
        VStack(spacing: 14) {
            TimelineView(.periodic(from: .now, by: 0.1)) { context in
                HStack(spacing: 12) {
                    ForEach(0..<2, id: \.self) { side in
                        Button {
                            c.press(side)
                        } label: {
                            VStack(spacing: 6) {
                                Text(side == 0 ? "Left" : "Right").font(.callout).foregroundStyle(.secondary)
                                Text(IntervalTimer.clock(c.remaining(side, context.date)))
                                    .font(.system(size: 48, weight: .bold, design: .rounded)).monospacedDigit()
                                Text("\(c.moves[side]) moves").font(.caption).foregroundStyle(.secondary)
                                if c.flagged == side { Text("Out of time").font(.headline).foregroundStyle(Theme.warn) }
                            }
                            .frame(maxWidth: .infinity, minHeight: 160)
                            .background(RoundedRectangle(cornerRadius: 16).fill(c.turn == side ? Theme.accent.opacity(0.22) : Color.primary.opacity(0.05)))
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(c.turn == side ? Theme.accent : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(side == 0 ? "a" : "l", modifiers: [])
                    }
                }
            }
            HStack {
                Stepper("\(c.minutes) min each", value: $c.minutes, in: 1...180)
                Stepper("+\(c.increment) s a move", value: $c.increment, in: 0...60)
                Spacer()
                Button("Pause") { c.pause() }.disabled(c.turn == nil)
                Button("Reset") { c.reset() }
            }
            Text("Click your clock (or press A for left, L for right) when you've moved. The first click starts the other player's clock.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Metronome

@MainActor
final class Metronome: ObservableObject {
    static let shared = Metronome()
    @Published var bpm = UserDefaults.standard.object(forKey: "toolbox.metronome.bpm") as? Int ?? 100 {
        didSet { UserDefaults.standard.set(bpm, forKey: "toolbox.metronome.bpm"); if isPlaying { restart() } }
    }
    @Published var beatsPerBar = UserDefaults.standard.object(forKey: "toolbox.metronome.beats") as? Int ?? 4 {
        didSet { UserDefaults.standard.set(beatsPerBar, forKey: "toolbox.metronome.beats") }
    }
    @Published var accent = true
    @Published private(set) var isPlaying = false
    @Published private(set) var beat = 0
    private var timer: Timer?
    private var taps: [Date] = []

    func toggle() { isPlaying ? stop() : play() }

    func play() {
        isPlaying = true
        beat = 0
        restart()
    }

    func stop() {
        timer?.invalidate(); timer = nil
        isPlaying = false
    }

    private func restart() {
        timer?.invalidate()
        let interval = 60.0 / Double(bpm)
        click()
        let t = Timer(timeInterval: interval, repeats: true) { _ in
            Task { @MainActor in Metronome.shared.click() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func click() {
        beat = beat % beatsPerBar + 1
        ToolSound.play(accent && beat == 1 ? "Pop" : "Tink")
    }

    /// Tap along to set the tempo.
    func tap() {
        let now = Date()
        taps = taps.filter { now.timeIntervalSince($0) < 3 } + [now]
        guard taps.count >= 2 else { return }
        let gaps = zip(taps.dropFirst(), taps).map { $0.timeIntervalSince($1) }
        let avg = gaps.reduce(0, +) / Double(gaps.count)
        bpm = min(250, max(30, Int((60 / avg).rounded())))
    }

    static func name(_ bpm: Int) -> String {
        switch bpm {
        case ..<60: return "Largo"
        case ..<76: return "Adagio"
        case ..<108: return "Andante"
        case ..<120: return "Moderato"
        case ..<156: return "Allegro"
        case ..<176: return "Vivace"
        default: return "Presto"
        }
    }
}

struct MetronomeView: View {
    @ObservedObject private var m = Metronome.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Surface {
                VStack(spacing: 14) {
                    ToolBigReadout(value: "\(m.bpm)", caption: "beats a minute · \(Metronome.name(m.bpm))", size: 64)
                    HStack(spacing: 10) {
                        ForEach(1...m.beatsPerBar, id: \.self) { b in
                            Circle()
                                .fill(m.isPlaying && m.beat == b ? (b == 1 && m.accent ? Theme.ember : Theme.accent) : Color.primary.opacity(0.12))
                                .frame(width: b == 1 ? 22 : 16, height: b == 1 ? 22 : 16)
                        }
                    }
                    .animation(.easeOut(duration: 0.08), value: m.beat)
                    Slider(value: Binding(get: { Double(m.bpm) }, set: { m.bpm = Int($0) }), in: 30...250)
                        .frame(maxWidth: 420)
                    HStack(spacing: 10) {
                        Button("−5") { m.bpm = max(30, m.bpm - 5) }
                        Button("−1") { m.bpm = max(30, m.bpm - 1) }
                        Button {
                            m.toggle()
                        } label: {
                            Label(m.isPlaying ? "Stop" : "Play", systemImage: m.isPlaying ? "stop.fill" : "play.fill").frame(minWidth: 80)
                        }
                        .buttonStyle(.borderedProminent).tint(m.isPlaying ? Theme.warn : Theme.accent)
                        .keyboardShortcut(.space, modifiers: [])
                        Button("+1") { m.bpm = min(250, m.bpm + 1) }
                        Button("+5") { m.bpm = min(250, m.bpm + 5) }
                    }
                    Button("Tap Tempo") { m.tap() }
                        .keyboardShortcut("t", modifiers: [])
                        .help("Tap along (or press T) to set the speed.")
                }
                .frame(maxWidth: .infinity)
            }
            Panel("Beats") {
                HStack {
                    Picker("Beats in a bar", selection: $m.beatsPerBar) {
                        ForEach(2...7, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented).frame(maxWidth: 260)
                    Toggle("Stronger first beat", isOn: $m.accent)
                }
                HStack(spacing: 6) {
                    Text("Common:").font(.caption).foregroundStyle(.secondary)
                    ForEach([60, 80, 100, 120, 140, 160], id: \.self) { b in
                        Button("\(b)") { m.bpm = b }.controlSize(.small)
                    }
                }
            }
        }
    }
}

// MARK: - Big clock

struct BigClockView: View {
    @AppStorage("toolbox.bigClock.seconds") private var seconds = true
    @AppStorage("toolbox.bigClock.24h") private var twentyFour = false

    var body: some View {
        VStack(spacing: 10) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(spacing: 4) {
                    Text(Self.time(context.date, seconds: seconds, twentyFour: twentyFour))
                        .font(.system(size: 120, weight: .thin, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.2)
                    Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.title2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            HStack {
                Toggle("Seconds", isOn: $seconds)
                Toggle("24-hour", isOn: $twentyFour)
                Spacer()
                Button {
                    BigClockScreen.show()
                } label: { Label("Fill the Screen", systemImage: "arrow.up.left.and.arrow.down.right") }
            }
            .font(.callout)
        }
    }

    static func time(_ date: Date, seconds: Bool, twentyFour: Bool) -> String {
        let f = DateFormatter()
        f.dateFormat = (twentyFour ? "HH:mm" : "h:mm") + (seconds ? ":ss" : "")
        return f.string(from: date)
    }
}

/// The big clock across the whole screen; click or Esc to close.
@MainActor
enum BigClockScreen {
    private static var window: NSWindow?

    static func show() {
        close()
        guard let screen = NSScreen.main else { return }
        let w = ClosableWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.level = .floating
        w.backgroundColor = .black
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView:
            BigClockView()
                .padding(60)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .environment(\.colorScheme, .dark)
                .onTapGesture(count: 2) { BigClockScreen.close() }
        )
        w.setFrame(screen.frame, display: true)
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }

    static func close() { window?.close(); window = nil }

    final class ClosableWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { BigClockScreen.close() }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { BigClockScreen.close() } else { super.keyDown(with: event) }
        }
    }
}

// MARK: - Sessions today

struct SessionsTodayView: View {
    @ObservedObject private var store = AppStore.shared
    @AppStorage("toolbox.sessions.target") private var target = 8

    var body: some View {
        let sessions = store.focusSessions(on: Date())
        let minutes = sessions.reduce(0) { $0 + $1.minutes }
        VStack(alignment: .leading, spacing: 16) {
            Surface {
                VStack(spacing: 14) {
                    ToolBigReadout(value: "\(sessions.count) of \(target)", caption: "focus blocks today · \(minutes) min")
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 10), count: 6), spacing: 10) {
                        ForEach(0..<max(target, sessions.count), id: \.self) { i in
                            Circle()
                                .fill(i < sessions.count ? (sessions[i].area?.color ?? Theme.accent) : Color.primary.opacity(0.1))
                                .frame(width: 30, height: 30)
                                .help(i < sessions.count ? "\(sessions[i].label.isEmpty ? "Focus" : sessions[i].label) · \(sessions[i].minutes) min at \(sessions[i].start.formatted(date: .omitted, time: .shortened))" : "")
                        }
                    }
                    HStack {
                        Stepper("Aim for \(target)", value: $target, in: 1...24)
                        Button("Start a 25 min block") { FocusTimer.shared.start(minutes: 25) }
                            .buttonStyle(.borderedProminent).tint(Theme.accent)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            Text("Each dot is a finished block from the Focus timer, coloured by its area.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

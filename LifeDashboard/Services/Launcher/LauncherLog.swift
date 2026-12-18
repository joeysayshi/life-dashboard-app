import SwiftUI
import AppKit

// MARK: - Log the day from the search box, a stopwatch and a breathing break (overnight, 12–13 Dec)

/// ⌘K rows that write to today's check-in (the same one the Today screen's Check-in panel shows):
/// - "water" adds a glass, "coffee" a cup (each row shows today's count).
/// - "mood 4", "energy 3" (1 to 5) and "sleep 7.5" (hours last night).
/// Plus two small tools:
/// - Stopwatch: "Start Stopwatch", then "Stop Stopwatch" (copies the time), with laps; the running time
///   shows in the menu bar panel while it runs.
/// - Breathe: "Breathe" opens a small floating circle that guides a one-minute box-breathing break
///   (in 4, hold 4, out 4, hold 4). Esc or a click closes it.
/// Switch: Settings, Search, "Handy tools", "Log the day, stopwatch and breathing" (launcher.log, on).
@MainActor
enum LauncherLog {
    static let key = "launcher.log"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static func commands() -> [PaletteCommand] {
        guard isOn else { return [] }
        let log = AppStore.shared.log()
        let target = AppStore.shared.data.settings.waterTarget
        var list: [PaletteCommand] = [
            PaletteCommand(id: "log.water", title: "Drank a Glass of Water", subtitle: "\(log.water) of \(target) today",
                           symbol: "drop.fill", group: "Check-in", keywords: "water drink glass hydrate log",
                           accessory: "Check-in", verb: "Add",
                           actions: [PaletteAction(title: "Take One Away", symbol: "minus.circle") {
                               AppStore.shared.updateLog(Date()) { $0.water = max(0, $0.water - 1) }
                           }]) {
                AppStore.shared.updateLog(Date()) { $0.water += 1 }
                LauncherHUD.show("Water: \(AppStore.shared.log().water) of \(target)", symbol: "drop.fill")
            },
            PaletteCommand(id: "log.coffee", title: "Had a Coffee", subtitle: "\(log.coffee) today",
                           symbol: "cup.and.saucer.fill", group: "Check-in", keywords: "coffee caffeine cup log",
                           accessory: "Check-in", verb: "Add",
                           actions: [PaletteAction(title: "Take One Away", symbol: "minus.circle") {
                               AppStore.shared.updateLog(Date()) { $0.coffee = max(0, $0.coffee - 1) }
                           }]) {
                AppStore.shared.updateLog(Date()) { $0.coffee += 1 }
                LauncherHUD.show("Coffee: \(AppStore.shared.log().coffee) today", symbol: "cup.and.saucer.fill")
            }
        ]
        let watch = Stopwatch.shared
        if watch.isRunning {
            list.append(PaletteCommand(id: "stopwatch.stop", title: "Stop Stopwatch", subtitle: "\(Stopwatch.text(watch.elapsed())) so far · Return stops and copies the time",
                                       symbol: "stopwatch.fill", group: "Stopwatch", keywords: "stopwatch timer stop lap",
                                       accessory: "Stopwatch", verb: "Stop",
                                       actions: [PaletteAction(title: "Lap", symbol: "flag") { Stopwatch.shared.lap() },
                                                 PaletteAction(title: "Reset", symbol: "arrow.counterclockwise") { Stopwatch.shared.reset() }]) {
                let time = Stopwatch.text(Stopwatch.shared.elapsed())
                Stopwatch.shared.stop()
                Paste.copy(time, message: "Stopped at \(time)")
            })
        } else {
            list.append(PaletteCommand(id: "stopwatch.start", title: watch.stoppedAt > 0 ? "Carry On with the Stopwatch" : "Start Stopwatch",
                                       subtitle: watch.stoppedAt > 0 ? "Stopped at \(Stopwatch.text(watch.stoppedAt))" : "Counts up; shows in the menu bar panel",
                                       symbol: "stopwatch", group: "Stopwatch", keywords: "stopwatch count up time start",
                                       accessory: "Stopwatch", verb: "Start",
                                       actions: watch.stoppedAt > 0 ? [PaletteAction(title: "Reset", symbol: "arrow.counterclockwise") { Stopwatch.shared.reset() }] : []) {
                Stopwatch.shared.start()
                LauncherHUD.show("Stopwatch started", symbol: "stopwatch")
            })
        }
        // The usual pattern and length, and today's count, come from BreatheMore (Services/Launcher/BreatheMore.swift).
        list.append(PaletteCommand(id: "breathe", title: "Breathe", subtitle: BreatheMore.usualSubtitle,
                                   symbol: "wind", group: "Calm", keywords: "breathe breathing calm relax box meditation stress pause",
                                   accessory: "Calm", verb: "Start") {
            BreatheMore.startUsual()
        })
        // Box, Relax (4-7-8) and Calm as their own rows.
        list += BreatheMore.commands()
        return list
    }

    /// "mood 4", "energy 3", "sleep 7.5".
    static func instantRows(_ text: String) -> [PaletteCommand] {
        guard isOn else { return [] }
        let (head, rest) = LauncherToolsCore.split(text.trimmingCharacters(in: .whitespaces).lowercased())
        guard let value = Double(rest.replacingOccurrences(of: "h", with: "").replacingOccurrences(of: "hours", with: "").trimmingCharacters(in: .whitespaces)) else { return [] }
        switch head {
        case "mood", "energy":
            guard value == value.rounded(), (1...5).contains(Int(value)) else { return [] }
            let level = Int(value)
            let words = head == "mood" ? Mood.name(level) : "\(level) of 5"
            return [PaletteCommand(id: "log.\(head)", title: "Today's \(head.capitalized): \(words)", subtitle: "Saved to today's check-in",
                                   symbol: head == "mood" ? Mood.symbol(level) : "bolt.fill", group: "Check-in",
                                   accessory: "Check-in", verb: "Save", remember: false) {
                AppStore.shared.updateLog(Date()) { log in
                    if head == "mood" { log.mood = level } else { log.energy = level }
                }
                LauncherHUD.show("\(head.capitalized) saved", symbol: "checkmark.circle.fill")
            }]
        case "sleep", "slept":
            guard value > 0, value <= 16 else { return [] }
            return [PaletteCommand(id: "log.sleep", title: "Slept \(String(format: value == value.rounded() ? "%.0f" : "%.1f", value)) Hours", subtitle: "Saved to today's check-in",
                                   symbol: "bed.double.fill", group: "Check-in", accessory: "Check-in", verb: "Save", remember: false) {
                AppStore.shared.updateLog(Date()) { $0.sleepHours = value }
                LauncherHUD.show("Sleep saved", symbol: "bed.double.fill")
            }]
        default:
            return []
        }
    }
}

// MARK: - Stopwatch

@MainActor
final class Stopwatch: ObservableObject {
    static let shared = Stopwatch()

    @Published private(set) var startedAt: Date?
    /// Time banked before the current run (after a stop, carry on adds to it).
    @Published private(set) var stoppedAt: TimeInterval = 0
    @Published private(set) var laps: [TimeInterval] = []

    var isRunning: Bool { startedAt != nil }

    func elapsed(_ now: Date = Date()) -> TimeInterval {
        stoppedAt + (startedAt.map { now.timeIntervalSince($0) } ?? 0)
    }

    func start() { if startedAt == nil { startedAt = Date() } }
    func stop() {
        guard let startedAt else { return }
        let run = Date().timeIntervalSince(startedAt)
        stoppedAt += run
        self.startedAt = nil
        // Counted for the nightly recap's "Timers" line (Services/TimerHistory.swift).
        TimerHistory.shared.recordStopwatch(seconds: run)
    }
    /// How long the current run has gone since the last start (0 when stopped).
    func runningSegment(_ now: Date = Date()) -> TimeInterval {
        startedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
    }
    func lap() {
        TimerHistory.shared.recordLap()
        laps.append(elapsed())
        LauncherHUD.show("Lap \(laps.count): \(Self.text(elapsed()))", symbol: "flag.fill")
    }
    func reset() {
        startedAt = nil
        stoppedAt = 0
        laps = []
    }

    /// "1:02.4" or "1:02:03".
    nonisolated static func text(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        let tenth = Int((seconds - Double(total)) * 10)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d.%d", m, s, tenth)
    }
}

/// In the menu bar panel while the stopwatch runs or is stopped with time on it.
struct StopwatchMenuBarRow: View {
    @ObservedObject private var watch = Stopwatch.shared

    var body: some View {
        if watch.isRunning || watch.stoppedAt > 0 {
            TimelineView(.periodic(from: .now, by: 0.1)) { context in
                HStack(spacing: 8) {
                    Image(systemName: watch.isRunning ? "stopwatch.fill" : "stopwatch")
                        .foregroundStyle(Theme.accent)
                    Text(Stopwatch.text(watch.elapsed(context.date)))
                        .font(.stat(15))
                        .monospacedDigit()
                    if !watch.laps.isEmpty {
                        Text("\(watch.laps.count) lap\(watch.laps.count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if watch.isRunning {
                        Button("Lap") { watch.lap() }
                        Button("Stop") { watch.stop() }
                    } else {
                        Button("Go On") { watch.start() }
                        Button("Reset") { watch.reset() }
                    }
                }
                .controlSize(.small)
            }
        }
    }
}

// MARK: - Breathe

/// A small floating window that guides one minute of box breathing.
@MainActor
enum BreathePanel {
    private static var panel: NSPanel?

    static func show() {
        close()
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 340),
                        styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.contentView = NSHostingView(rootView: BreatheView { BreathePanel.close() })
        p.center()
        p.orderFrontRegardless()
        p.makeKey()
        panel = p
    }

    static func close() {
        panel?.close()
        panel = nil
    }
}

private struct BreatheView: View {
    var done: () -> Void
    @State private var started = Date()

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSince(started)
            let phase = Int(t / 4) % 4
            let within = (t.truncatingRemainder(dividingBy: 4)) / 4
            let scale: Double = phase == 0 ? 0.45 + 0.55 * within : (phase == 1 ? 1 : (phase == 2 ? 1 - 0.55 * within : 0.45))
            let words = ["Breathe in", "Hold", "Breathe out", "Hold"][phase]
            let left = max(0, 64 - Int(t))
            VStack(spacing: 18) {
                ZStack {
                    Circle().fill(Theme.accent.opacity(0.12)).frame(width: 200, height: 200)
                    Circle().fill(Theme.accent.opacity(0.55)).frame(width: 200 * scale, height: 200 * scale)
                    Text("\(4 - Int(t.truncatingRemainder(dividingBy: 4)))")
                        .font(.stat(28))
                        .foregroundStyle(.white)
                }
                Text(left == 0 ? "Nicely done" : words)
                    .font(.title3.weight(.medium))
                Text(left == 0 ? "Click to close" : "\(left) s left · Esc to stop")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { if left == 0 { done() } }
            .onChange(of: left == 0) { _, finished in
                if finished { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { done() } }
            }
        }
        .padding(20)
        .background(.regularMaterial)
        .onExitCommand { done() }
    }
}

/// Settings, Search, "Handy tools".
struct LauncherLogSettings: View {
    @AppStorage(LauncherLog.key) private var isOn = true

    var body: some View {
        Toggle("Log the day, stopwatch and breathing", isOn: $isOn)
        Text("\u{201C}water\u{201D} and \u{201C}coffee\u{201D} add to today's check-in, \u{201C}mood 4\u{201D}, \u{201C}energy 3\u{201D} and \u{201C}sleep 7.5\u{201D} save it; Start Stopwatch (shown in the menu bar panel while it runs) and Breathe (a one-minute guided break).")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}

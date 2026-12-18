import SwiftUI
import AppKit

// MARK: - Saved timers as one-click chips on Today (13 Dec daily feature)

/// Small one-click chips ("Pasta 12 min", "Tea 4 min") at the bottom of the Today screen's
/// "Timers" panel, one for each named timer Joey remembers (Services/JoeyTimerPresets.swift).
/// With this on, the Timers panel stays on Today even when nothing is running, so a saved timer
/// is always one click away without asking Joey or opening the ⌘K box.
///
/// - A click starts the timer with its saved length (the same as "Joey, pasta timer").
/// - A chip whose timer is already running gets a small dot; clicking it starts another one.
/// - Right-click a chip to start it, start it with a few minutes more or less, or forget it.
/// - "How many" picks how many chips show (the most recently used first).
///
/// Needs "Remember named timers" on, since the chips are that list. Switch UserDefaults
/// today.timers.chips (off at first) and today.timers.chips.count (6), in Settings, Joey, under
/// "Remember named timers". Everything stays on this Mac; nothing goes online and Tap In isn't
/// touched.
enum JoeyTimerChips {
    static let key = "today.timers.chips"
    static let countKey = "today.timers.chips.count"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    // MARK: The usual timer around now (13 Dec daily feature)

    /// A soft orange ring on the chip you usually start around this time of day, so the Today
    /// chips match the welcome screen's "Pasta timer?" (TapIn/WelcomeAskTimer.swift, which decides
    /// what "usually" means: started on at least two days in the last four weeks within 45 minutes
    /// of now, not running and not started in the last three hours). Hover says when you usually
    /// start it; right-click for "No ring today". Uses only the start times already kept on this
    /// Mac while "Remember named timers" is on. Switch UserDefaults today.timers.chips.usual (off
    /// at first); "No ring today" in today.timers.chips.usual.notToday ("2026-12-13|pasta").
    static let usualKey = "today.timers.chips.usual"
    static let usualNotTodayKey = "today.timers.chips.usual.notToday"

    /// Today's date as "2026-12-13".
    private static func dayText(_ date: Date = Date()) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Names given "No ring today" today.
    static var usualClosedToday: Set<String> {
        let saved = UserDefaults.standard.string(forKey: usualNotTodayKey) ?? ""
        let parts = saved.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0] == dayText() else { return [] }
        return Set(parts[1].split(separator: ",").map(String.init))
    }

    static func noRingToday(_ preset: JoeyTimerPresets.Preset) {
        var names = usualClosedToday
        names.insert(preset.id)
        UserDefaults.standard.set(dayText() + "|" + names.sorted().joined(separator: ","), forKey: usualNotTodayKey)
    }

    /// The saved timer to ring now, or nil.
    @MainActor
    static func usual(now: Date = Date()) -> WelcomeAskTimer.Starter? {
        guard UserDefaults.standard.bool(forKey: usualKey) else { return nil }
        return WelcomeAskTimer.usual(now: now, skip: usualClosedToday)
    }

    /// "Pasta" for a saved timer called "pasta".
    static func shortName(_ preset: JoeyTimerPresets.Preset) -> String {
        preset.name.prefix(1).uppercased() + String(preset.name.dropFirst())
    }

    /// Starts a saved timer from a chip, with a small note at the top of the screen either way.
    @MainActor
    static func start(_ preset: JoeyTimerPresets.Preset, extra: TimeInterval = 0) {
        var chosen = preset
        chosen.seconds = max(1, min(24 * 3600, preset.seconds + extra))
        let name = shortName(preset)
        if extra == 0 {
            if JoeyTimerPresets.shared.start(chosen) != nil {
                LauncherHUD.show("\(name) · \(JoeyTimers.lengthText(chosen.seconds))", symbol: "timer")
                return
            }
        } else if JoeyTimers.shared.add(label: preset.name, seconds: chosen.seconds) != nil {
            // A one-off length: JoeyTimers.add learns it only when "Learn the length" is on.
            LauncherHUD.show("\(name) · \(JoeyTimers.lengthText(chosen.seconds))", symbol: "timer")
            return
        }
        LauncherHUD.show("\(JoeyTimers.most) timers are already running", symbol: "exclamationmark.triangle")
    }
}

// MARK: - The chips

/// The chips row at the bottom of the Timers panel. Shows nothing while switched off or empty.
@MainActor
struct JoeyTimerChipsRow: View {
    @ObservedObject private var presets = JoeyTimerPresets.shared
    @ObservedObject private var timers = JoeyTimers.shared
    @AppStorage(JoeyTimerChips.key) private var isOn = false
    @AppStorage(JoeyTimerPresets.key) private var presetsOn = false
    @AppStorage(JoeyTimerChips.countKey) private var howMany = 6
    // Watched so the ring comes and goes as soon as it's switched or closed for today.
    @AppStorage(JoeyTimerChips.usualKey) private var usualOn = false
    @AppStorage(JoeyTimerChips.usualNotTodayKey) private var usualClosedText = ""

    var body: some View {
        let shown = Array(presets.presets.prefix(max(1, min(howMany, JoeyTimerPresets.most))))
        if isOn, presetsOn, !shown.isEmpty {
            // Checked again each minute, so the ring follows the time of day.
            TimelineView(.everyMinute) { context in
                let usual = usualOn ? JoeyTimerChips.usual(now: context.date) : nil
                VStack(alignment: .leading, spacing: 6) {
                    if timers.items.isEmpty {
                        if let usual, shown.contains(where: { $0.id == usual.preset.id }) {
                            Text("Saved timers · you usually start \(usual.name.lowercased()) around now")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Saved timers · one click starts one")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ChipFlow(spacing: 6) {
                        ForEach(shown) { preset in
                            chip(preset, usual: usual?.preset.id == preset.id ? usual : nil)
                        }
                    }
                }
            }
        }
    }

    private func isRunning(_ preset: JoeyTimerPresets.Preset) -> Bool {
        timers.items.contains { JoeyTimerPresets.normal($0.label) == preset.id }
    }

    private func chip(_ preset: JoeyTimerPresets.Preset, usual: WelcomeAskTimer.Starter? = nil) -> some View {
        let running = isRunning(preset)
        let name = JoeyTimerChips.shortName(preset)
        let length = JoeyTimers.lengthText(preset.seconds)
        var helpText = running
            ? "\(name) is already running. Click to start another \(length) timer."
            : "Start the \(name.lowercased()) timer: \(length), ends at \(Date().addingTimeInterval(preset.seconds).formatted(date: .omitted, time: .shortened))."
        if let usual {
            let time = usual.usual.formatted(date: .omitted, time: .shortened)
            helpText += " You usually start it around \(time), on \(usual.days) days in the last four weeks."
        }
        return Button {
            JoeyTimerChips.start(preset)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: running ? "timer.circle.fill" : "timer")
                    .foregroundStyle(Theme.ember)
                Text(verbatim: name)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Text(length)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .font(.caption)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(running ? Theme.ember.opacity(0.14) : Theme.track.opacity(0.6)))
            // The usual timer around now: a soft orange ring (off at first).
            .overlay {
                if usual != nil {
                    Capsule().strokeBorder(Theme.ember.opacity(0.6), lineWidth: 1.5)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel("Start \(name) timer, \(length)" + (usual != nil ? ", usually started around now" : ""))
        .contextMenu {
            Button("Start \(name) · \(length)") { JoeyTimerChips.start(preset) }
            if preset.seconds > 60 {
                Button("Start with 1 minute less") { JoeyTimerChips.start(preset, extra: -60) }
            }
            Button("Start with 1 minute more") { JoeyTimerChips.start(preset, extra: 60) }
            Button("Start with 5 minutes more") { JoeyTimerChips.start(preset, extra: 300) }
            Divider()
            if usual != nil {
                Button("No ring today") {
                    JoeyTimerChips.noRingToday(preset)
                    usualClosedText = UserDefaults.standard.string(forKey: JoeyTimerChips.usualNotTodayKey) ?? ""
                }
            }
            Button("Forget \(name)") { _ = JoeyTimerPresets.shared.forget(preset.name) }
        }
    }
}

/// Lays the chips out left to right, wrapping onto a new line when the panel is narrow.
private struct ChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

// MARK: - Settings

/// Under "Remember named timers" in Settings, Joey (shown while that's on).
struct JoeyTimerChipsSettings: View {
    @AppStorage(JoeyTimerChips.key) private var isOn = false
    @AppStorage(JoeyTimerChips.countKey) private var howMany = 6

    var body: some View {
        Toggle("Show saved timers as one-click chips on the Today screen, even when nothing is running", isOn: $isOn)
        if isOn {
            Picker("How many chips", selection: $howMany) {
                ForEach([3, 4, 6, 8, 10], id: \.self) { n in
                    Text("\(n)").tag(n)
                }
            }
            .frame(maxWidth: 220)
            Text("They sit at the bottom of the Timers panel, above Clocks, most recently used first. Right-click a chip to start it a minute shorter or longer, or to forget it.")
                .font(.callout)
                .foregroundStyle(.secondary)
            JoeyTimerChipsUsualSettings()
        }
    }
}

/// The ring switch, under the chips switch.
struct JoeyTimerChipsUsualSettings: View {
    @AppStorage(JoeyTimerChips.usualKey) private var usualOn = false

    var body: some View {
        Toggle("A soft orange ring on the chip you usually start around now", isOn: $usualOn)
            .help("Rings a saved timer you started on at least \(WelcomeAskTimer.fewestDays) days in the last four weeks within 45 minutes of now, the same rule as the welcome screen's \u{201C}Pasta timer?\u{201D}. Not while it's running or if you started it in the last three hours. Right-click the chip for \u{201C}No ring today\u{201D}.")
        if usualOn {
            Text("Start times are noted on this Mac while \u{201C}Remember named timers\u{201D} is on, so the ring shows up after a couple of days of use.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

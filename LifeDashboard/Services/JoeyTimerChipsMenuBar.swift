import SwiftUI
import AppKit

// MARK: - Saved timers in the menu bar panel (13 Dec daily feature)

/// The same one-click chips as the Today screen's Timers panel (Services/JoeyTimerChips.swift),
/// in the menu bar panel, right under its "Timers" block. A pasta timer starts from the menu bar
/// without opening the main window or asking Joey.
///
/// - A click starts the saved timer with its saved length (the same as "Joey, pasta timer").
/// - A chip whose timer is already running gets a filled icon and an orange tint; clicking it
///   starts another one.
/// - Right-click a chip for a minute less or more, five more, or Forget.
/// - While running timers show above, the chips sit straight under them; with nothing running
///   they get their own small "Saved timers" heading.
///
/// Needs "Remember named timers" on, since the chips are that list. Switch UserDefaults
/// menubar.timers.chips (off at first) and menubar.timers.chips.count (4), in Settings, General,
/// "Menu bar panel", under Joey's running timers. Everything stays on this Mac; nothing goes
/// online and Tap In isn't touched.
enum JoeyTimerChipsMenuBar {
    static let key = "menubar.timers.chips"
    static let countKey = "menubar.timers.chips.count"

    // MARK: The usual timer around now (13 Dec daily feature)

    /// The same soft orange ring as the Today screen's chips (Services/JoeyTimerChips.swift) on the
    /// menu bar chip you usually start around this time of day. The rule is the welcome screen's
    /// "Pasta timer?" (TapIn/WelcomeAskTimer.swift): started on at least two days in the last four
    /// weeks within 45 minutes of now, not running and not started in the last three hours.
    /// "No ring today" is shared with the Today chips, so closing it in one place closes it in both.
    /// Switch UserDefaults menubar.timers.chips.usual (off at first), its own switch so the panel
    /// and Today can differ.
    static let usualKey = "menubar.timers.chips.usual"

    /// The saved timer to ring in the menu bar panel now, or nil.
    @MainActor
    static func usual(now: Date = Date()) -> WelcomeAskTimer.Starter? {
        guard UserDefaults.standard.bool(forKey: usualKey) else { return nil }
        return WelcomeAskTimer.usual(now: now, skip: JoeyTimerChips.usualClosedToday)
    }
}

// MARK: - The chips

/// The chips under the menu bar panel's Timers block. Shows nothing while switched off or empty.
@MainActor
struct JoeyTimerChipsMenuBarRow: View {
    @ObservedObject private var presets = JoeyTimerPresets.shared
    @ObservedObject private var timers = JoeyTimers.shared
    @AppStorage(JoeyTimerChipsMenuBar.key) private var isOn = false
    @AppStorage(JoeyTimerChipsMenuBar.countKey) private var howMany = 4
    @AppStorage(JoeyTimerPresets.key) private var presetsOn = false
    @AppStorage(JoeyTimers.key) private var timersOn = true
    @AppStorage(JoeyTimersMore.menuBarKey) private var runningShown = false
    // Watched so the ring comes and goes as soon as it's switched or closed for today.
    @AppStorage(JoeyTimerChipsMenuBar.usualKey) private var usualOn = false
    @AppStorage(JoeyTimerChips.usualNotTodayKey) private var usualClosedText = ""

    var body: some View {
        let shown = Array(presets.presets.prefix(max(1, min(howMany, JoeyTimerPresets.most))))
        if isOn, presetsOn, timersOn, !shown.isEmpty {
            // Checked again each minute, so the ring follows the time of day.
            TimelineView(.everyMinute) { context in
                let usual = usualOn ? JoeyTimerChipsMenuBar.usual(now: context.date) : nil
                VStack(alignment: .leading, spacing: 6) {
                    // The running block above already has a "Timers" heading.
                    if !(runningShown && !timers.items.isEmpty) {
                        Text("Saved timers")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                    }
                    MenuBarChipFlow(spacing: 6) {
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
            : "Start the \(name.lowercased()) timer: \(length)."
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

/// Lays the chips out left to right, wrapping onto a new line when the panel is narrow
/// (the same as the Today screen's chips).
private struct MenuBarChipFlow: Layout {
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

/// In Settings, General, "Menu bar panel", under Joey's running timers.
struct JoeyTimerChipsMenuBarSettings: View {
    @AppStorage(JoeyTimerChipsMenuBar.key) private var isOn = false
    @AppStorage(JoeyTimerChipsMenuBar.countKey) private var howMany = 4
    @AppStorage(JoeyTimerPresets.key) private var presetsOn = false
    @AppStorage(JoeyTimerChipsMenuBar.usualKey) private var usualOn = false

    var body: some View {
        Toggle("Show saved timers as one-click chips (\u{201C}Pasta 12 min\u{201D}), even when nothing is running", isOn: $isOn)
        if isOn {
            Picker("How many chips", selection: $howMany) {
                ForEach([2, 3, 4, 6, 8], id: \.self) { n in
                    Text("\(n)").tag(n)
                }
            }
            .frame(maxWidth: 220)
            .padding(.leading, 20)
            Toggle("A soft orange ring on the chip you usually start around now", isOn: $usualOn)
                .help("Rings a saved timer you started on at least \(WelcomeAskTimer.fewestDays) days in the last four weeks within 45 minutes of now, the same rule as the Today chips and the welcome screen's \u{201C}Pasta timer?\u{201D}. Not while it's running or if you started it in the last three hours. Right-click the chip for \u{201C}No ring today\u{201D}, which also hides it on Today.")
                .padding(.leading, 20)
            if !presetsOn {
                Text("Needs \u{201C}Remember named timers\u{201D} in Settings, Joey, under \u{201C}Joey can set timers\u{201D}.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
            }
        }
    }
}

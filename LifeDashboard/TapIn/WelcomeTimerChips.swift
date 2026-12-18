import SwiftUI
import AppKit

// MARK: - Saved timers on the welcome screen (13 Dec daily feature)

/// The same one-click chips as the Today screen's Timers panel (Services/JoeyTimerChips.swift) and
/// the menu bar panel (Services/JoeyTimerChipsMenuBar.swift), on the welcome screen right under the
/// Quick capture box. Walk in, tap in, and the pasta timer is one click away.
///
/// - A click starts the saved timer with its saved length (the same as "Joey, pasta timer"), and a
///   quiet line under the chips says so ("Pasta timer started · rings at 6:42 pm"). The welcome
///   screen stays up, so you can still type a task or open an app.
/// - A chip whose timer is already running gets a filled icon and an orange tint; clicking it
///   starts another one.
/// - Right-click a chip for a minute less or more, five more, or Forget.
/// - Most recently used first, the same order as the other chips.
///
/// Shows only while the Quick capture section shows. Needs "Remember named timers" on (Settings,
/// Joey), since the chips are that list. Switch UserDefaults welcome.timerChips (off at first) and
/// welcome.timerChips.count (4), on the Tap In screen, "Customise the welcome screen", under
/// "Quick capture". Everything stays on this Mac; nothing goes online, and Tap In's lock and checks
/// aren't touched (the welcome screen only shows after a tap in).
enum WelcomeTimerChips {
    static let key = "welcome.timerChips"
    static let countKey = "welcome.timerChips.count"
}

// MARK: - The chips

/// Shown under the Quick capture box. Shows nothing while switched off or empty.
@MainActor
struct WelcomeTimerChipsRow: View {
    @ObservedObject private var presets = JoeyTimerPresets.shared
    @ObservedObject private var timers = JoeyTimers.shared
    @AppStorage(WelcomeTimerChips.key) private var isOn = false
    @AppStorage(WelcomeTimerChips.countKey) private var howMany = 4
    @AppStorage(JoeyTimerPresets.key) private var presetsOn = false
    @AppStorage(JoeyTimers.key) private var timersOn = true
    /// "Pasta timer started · rings at 6:42 pm", after a click.
    @State private var started: String?

    var body: some View {
        let shown = Array(presets.presets.prefix(max(1, min(howMany, JoeyTimerPresets.most))))
        if isOn, presetsOn, timersOn, !shown.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    Label("Timers", systemImage: "timer")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .help("Your saved timers. One click starts one; right-click for a minute more or less.")
                    WelcomeChipFlow(spacing: 8) {
                        ForEach(shown) { preset in
                            chip(preset)
                        }
                    }
                }
                if let started {
                    Label(started, systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
            }
            .padding(.leading, 6)
            .animation(.easeOut(duration: 0.15), value: started)
        }
    }

    private func isRunning(_ preset: JoeyTimerPresets.Preset) -> Bool {
        timers.items.contains { JoeyTimerPresets.normal($0.label) == preset.id }
    }

    /// Starts it, says so under the chips and keeps the welcome screen up.
    private func start(_ preset: JoeyTimerPresets.Preset, extra: TimeInterval = 0) {
        let before = timers.items.count
        JoeyTimerChips.start(preset, extra: extra)
        let name = JoeyTimerChips.shortName(preset)
        if timers.items.count > before {
            let seconds = max(1, min(24 * 3600, preset.seconds + extra))
            let rings = Date().addingTimeInterval(seconds).formatted(date: .omitted, time: .shortened)
            started = "\(name) timer started · \(JoeyTimers.lengthText(seconds)), rings at \(rings)"
            NSSound(named: "Pop")?.play()
        } else {
            started = "\(JoeyTimers.most) timers are already running, so \(name.lowercased()) didn't start"
        }
        WelcomeWindow.shared.stayOpen()
    }

    private func chip(_ preset: JoeyTimerPresets.Preset) -> some View {
        let running = isRunning(preset)
        let name = JoeyTimerChips.shortName(preset)
        let length = JoeyTimers.lengthText(preset.seconds)
        return Button {
            start(preset)
        } label: {
            HStack(spacing: 6) {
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
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(running ? Theme.ember.opacity(0.14) : Color.primary.opacity(0.06)))
            .overlay(Capsule().strokeBorder(running ? Theme.ember.opacity(0.35) : Color.clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(running
              ? "\(name) is already running. Click to start another \(length) timer."
              : "Start the \(name.lowercased()) timer: \(length).")
        .accessibilityLabel("Start \(name) timer, \(length)")
        .contextMenu {
            Button("Start \(name) · \(length)") { start(preset) }
            if preset.seconds > 60 {
                Button("Start with 1 minute less") { start(preset, extra: -60) }
            }
            Button("Start with 1 minute more") { start(preset, extra: 60) }
            Button("Start with 5 minutes more") { start(preset, extra: 300) }
            Divider()
            Button("Forget \(name)") {
                _ = JoeyTimerPresets.shared.forget(preset.name)
                WelcomeWindow.shared.stayOpen()
            }
        }
    }
}

/// Lays the chips out left to right, wrapping onto a new line when the welcome screen is narrow
/// (the same as the Today screen's and menu bar's chips).
private struct WelcomeChipFlow: Layout {
    var spacing: CGFloat = 8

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

/// On the Tap In screen, "Customise the welcome screen", under "Quick capture".
struct WelcomeTimerChipsSettings: View {
    @AppStorage(WelcomeTimerChips.key) private var isOn = false
    @AppStorage(WelcomeTimerChips.countKey) private var howMany = 4
    @AppStorage(JoeyTimerPresets.key) private var presetsOn = false

    var body: some View {
        Toggle(isOn: $isOn) {
            Label("Saved timers as one-click chips (\u{201C}Pasta 12 min\u{201D}) under the box", systemImage: "timer")
        }
        .help("Joey's saved timers show under the Quick capture box. One click starts one and the welcome screen stays up; right-click for a minute more or less, or Forget.")
        if isOn {
            Picker("How many chips", selection: $howMany) {
                ForEach([2, 3, 4, 6, 8], id: \.self) { n in
                    Text("\(n)").tag(n)
                }
            }
            .frame(maxWidth: 220)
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

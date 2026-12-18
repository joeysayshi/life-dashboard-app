import SwiftUI

// MARK: - Recent names on the welcome screen

/// Your last few focus block names as chips in the welcome screen's focus row (under
/// "Today's habits", beside Start focus), so the work you did recently starts again with one
/// click: the same name, filed under the area it had last time, and closes the welcome screen.
/// It uses the same list as the menu bar panel's chips (MenuBarRecentNames.names), so both
/// always agree. The length is the usual length for that name (the longest of its last three
/// blocks, so a block stopped early doesn't shrink it), or your usual focus length if you'd rather.
/// Shown while no block is running; the focus row itself needs the daily focus goal on.
///
/// Switches: Tap In screen, "Customise the welcome screen", Today's habits, under the focus
/// streak switch: "Recent block names, one click to start again" (UserDefaults welcome.focusRecent,
/// on), "How many" 3/4/5/6 (welcome.focusRecentCount, 4) and "Use the length from last time"
/// (welcome.focusRecentLength, on). Nothing new is saved or sent anywhere.
@MainActor
enum WelcomeRecentNames {
    static let onKey = "welcome.focusRecent"
    static let countKey = "welcome.focusRecentCount"
    static let lengthKey = "welcome.focusRecentLength"

    /// The streak saver names its own blocks; starting one of those again by name makes no sense.
    private static let skipped: Set<String> = ["streak saver"]

    /// Newest first, one per name, up to `limit`.
    static func names(limit: Int) -> [MenuBarRecentNames.Name] {
        Array(MenuBarRecentNames.names(limit: limit + skipped.count)
            .filter { !skipped.contains($0.id) }
            .prefix(limit))
    }

    /// How long a chip's block runs: the name's usual length, or the usual focus length.
    static func minutes(for name: MenuBarRecentNames.Name) -> Int {
        let usual = AppStore.shared.data.settings.focusMinutes
        let useLast = UserDefaults.standard.object(forKey: lengthKey) as? Bool ?? true
        return useLast && name.minutes > 0 ? name.minutes : usual
    }

    /// Starts the block again with its name and area, kept for the whole block (like the menu bar's chips).
    static func start(_ name: MenuBarRecentNames.Name) {
        let timer = FocusTimer.shared
        guard !timer.isActive else { return }
        let memory = FocusAreaMemory.shared
        memory.choose(name.area)
        memory.holdForBlock()
        timer.label = name.label
        timer.start(minutes: minutes(for: name))
    }
}

/// The chips, at the bottom of the welcome screen's focus row while the timer is idle.
struct WelcomeRecentNamesRow: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var timer = FocusTimer.shared
    @AppStorage(WelcomeRecentNames.onKey) private var isOn = true
    @AppStorage(WelcomeRecentNames.countKey) private var count = 4
    @AppStorage(WelcomeRecentNames.lengthKey) private var useLast = true
    /// Closes the welcome screen once a block starts.
    let close: () -> Void

    var body: some View {
        if isOn && !timer.isActive {
            let _ = (store.data.focus.count, useLast)
            let names = WelcomeRecentNames.names(limit: count)
            if !names.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Label("Again", systemImage: "arrow.counterclockwise")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .help("Blocks you did recently. Click one to start it again with the same name and area.")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(names) { name in
                            chip(name)
                        }
                    }
                }
                .padding(.leading, 48)
            }
        }
    }

    private func chip(_ name: MenuBarRecentNames.Name) -> some View {
        let minutes = WelcomeRecentNames.minutes(for: name)
        let color = name.area?.color ?? Color.secondary
        return Button {
            WelcomeRecentNames.start(name)
            close()
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                Text(name.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text("\(minutes) min")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.25)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Start \u{201C}\(name.label)\u{201D} again for \(MenuBarFocusName.lengthText(minutes)), filed under \(name.area?.title ?? "no area"), and go to your desktop. Last done \(MenuBarRecentNames.whenText(name.last)).")
        .accessibilityLabel("Start \(name.label) again, \(minutes) minutes, \(name.area?.title ?? "no area")")
    }
}

/// The switches, in "Customise the welcome screen", Today's habits, under the focus streak switch.
struct WelcomeRecentNamesSettings: View {
    @AppStorage(WelcomeRecentNames.onKey) private var isOn = true
    @AppStorage(WelcomeRecentNames.countKey) private var count = 4
    @AppStorage(WelcomeRecentNames.lengthKey) private var useLast = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                Label("Recent block names, one click to start again", systemImage: "arrow.counterclockwise")
            }
            .help("Your last few focus block names show as chips in the focus row, each in its area's colour. A click starts that block again with the same name and area and goes to your desktop.")
            if isOn {
                HStack(spacing: 12) {
                    Picker("How many", selection: $count) {
                        ForEach([3, 4, 5, 6], id: \.self) { n in
                            Text("\(n)").tag(n)
                        }
                    }
                    .fixedSize()
                    Toggle("Use the length from last time", isOn: $useLast)
                        .help("On: a chip runs as long as that name usually does (the longest of its last three blocks). Off: every chip uses your usual focus length.")
                }
                .padding(.leading, 22)
            }
        }
    }
}

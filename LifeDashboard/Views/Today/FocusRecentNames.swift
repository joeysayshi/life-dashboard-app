import SwiftUI

// MARK: - Recent names on the Focus screen's timer

/// Your last few focus block names as chips under "What are you working on?" on the Focus
/// screen's timer, so the main window starts a recent block in one click too: the same name,
/// filed under the area it had last time (kept for the whole block). It uses the same list as
/// the menu bar panel's and welcome screen's chips (MenuBarRecentNames.names), so all three agree.
/// The length is that name's usual length (the longest of its last three blocks, so a block
/// stopped early doesn't shrink it), or the length picked on the timer if you'd rather.
/// While you type in the name field, the chips narrow to the names that match.
/// Shown while no block is running, in the focus phase only.
///
/// Switches: the little sliders menu on the timer's area line: "Recent names under the name field"
/// (UserDefaults focusRecent.on, on), "How many" 3/4/5/6 (focusRecent.count, 4) and
/// "Use the length from last time" (focusRecent.length, on). Nothing new is saved or sent anywhere.
@MainActor
enum FocusRecentNames {
    static let onKey = "focusRecent.on"
    static let countKey = "focusRecent.count"
    static let lengthKey = "focusRecent.length"

    /// The streak saver names its own blocks; starting one of those again by name makes no sense.
    private static let skipped: Set<String> = ["streak saver"]

    /// Newest first, one per name, up to `limit`, narrowed to what's typed.
    static func names(limit: Int, matching typed: String) -> [MenuBarRecentNames.Name] {
        Array(MenuBarRecentNames.names(limit: limit + skipped.count, matching: typed)
            .filter { !skipped.contains($0.id) }
            .prefix(limit))
    }

    /// How long a chip's block runs: the name's usual length, or the length picked on the timer.
    static func minutes(for name: MenuBarRecentNames.Name) -> Int {
        let usual = AppStore.shared.data.settings.focusMinutes
        let useLast = UserDefaults.standard.object(forKey: lengthKey) as? Bool ?? true
        return useLast && name.minutes > 0 ? name.minutes : usual
    }

    /// Starts the block again with its name and area, kept for the whole block (like the menu bar's chips).
    static func start(_ name: MenuBarRecentNames.Name) {
        let timer = FocusTimer.shared
        guard !timer.isActive, timer.phase == .focus else { return }
        let memory = FocusAreaMemory.shared
        memory.choose(name.area)
        memory.holdForBlock()
        timer.label = name.label
        timer.start(minutes: minutes(for: name))
    }
}

/// The chips, under the name field on the Focus screen's timer while it's idle.
struct FocusRecentNamesRow: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var timer = FocusTimer.shared
    @AppStorage(FocusRecentNames.onKey) private var isOn = true
    @AppStorage(FocusRecentNames.countKey) private var count = 4
    @AppStorage(FocusRecentNames.lengthKey) private var useLast = true

    var body: some View {
        if isOn && !timer.isActive && timer.phase == .focus {
            let _ = (store.data.focus.count, store.data.settings.focusMinutes, useLast)
            let names = FocusRecentNames.names(limit: count, matching: timer.label)
            if !names.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label(timer.label.trimmingCharacters(in: .whitespaces).isEmpty ? "Again" : "Matching", systemImage: "arrow.counterclockwise")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Blocks you did recently. Click one to start it again with the same name and area.")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(names) { name in
                            chip(name)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeOut(duration: 0.15), value: names.map(\.id))
            }
        }
    }

    private func chip(_ name: MenuBarRecentNames.Name) -> some View {
        let minutes = FocusRecentNames.minutes(for: name)
        let color = name.area?.color ?? Color.secondary
        return Button {
            FocusRecentNames.start(name)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                Text(name.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text("\(minutes) min")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.25)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Start \u{201C}\(name.label)\u{201D} again for \(MenuBarFocusName.lengthText(minutes)), filed under \(name.area?.title ?? "no area"). Last done \(MenuBarRecentNames.whenText(name.last)).")
        .accessibilityLabel("Start \(name.label) again, \(minutes) minutes, \(name.area?.title ?? "no area")")
    }
}

/// The switches, in the little sliders menu on the timer's area line (FocusAreaHint).
struct FocusRecentNamesMenuItems: View {
    @AppStorage(FocusRecentNames.onKey) private var isOn = true
    @AppStorage(FocusRecentNames.countKey) private var count = 4
    @AppStorage(FocusRecentNames.lengthKey) private var useLast = true

    var body: some View {
        Toggle("Recent names under the name field", isOn: $isOn)
        if isOn {
            Picker("How many recent names", selection: $count) {
                ForEach([3, 4, 5, 6], id: \.self) { n in
                    Text("\(n)").tag(n)
                }
            }
            Toggle("Use the length from last time", isOn: $useLast)
        }
    }
}

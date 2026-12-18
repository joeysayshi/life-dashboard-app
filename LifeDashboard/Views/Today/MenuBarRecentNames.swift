import SwiftUI

// MARK: - Recent names in the menu bar

/// The last few block names as little chips under "Name the next block" in the menu bar panel,
/// so the same work can start again with one click, filed under the area it had last time.
/// The length is the usual length for that name (the longest of its last few blocks, so a block
/// stopped early doesn't shrink it), or your usual focus length if you'd rather.
/// While you type in the field, the chips narrow to the names that match, like a little autocomplete.
///
/// Names come from the focus blocks already logged (AppStore.shared.data.focus), newest first,
/// one chip per name. Nothing new is saved or sent.
///
/// Switches: Settings, General, "Focus timer", under "Name the next block":
/// "Recent names under it" (UserDefaults menuBar.focusRecent, on), "How many" 3/4/5/6
/// (menuBar.focusRecentCount, 4) and "Use the length from last time" (menuBar.focusRecentLength, on).
@MainActor
enum MenuBarRecentNames {
    static let onKey = "menuBar.focusRecent"
    static let countKey = "menuBar.focusRecentCount"
    static let lengthKey = "menuBar.focusRecentLength"

    /// Only blocks from the last few weeks count, so old work drops off by itself.
    static let lookBackDays = 45

    struct Name: Identifiable, Hashable {
        var label: String
        var area: LifeArea?
        /// The longest of this name's last few blocks, rounded to 5 min.
        var minutes: Int
        var last: Date
        var id: String { label.lowercased() }
    }

    /// Newest first, one per name (case and spacing ignored), up to `limit`.
    /// With `matching` text, only the names that contain it (and aren't exactly it).
    static func names(limit: Int, matching typed: String = "") -> [Name] {
        let since = Calendar.current.date(byAdding: .day, value: -lookBackDays, to: Date()) ?? .distantPast
        let sessions = AppStore.shared.data.focus
            .filter { $0.start >= since }
            .sorted { $0.start > $1.start }
        let query = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var order: [String] = []
        var found: [String: Name] = [:]
        var lengths: [String: [Int]] = [:]
        for session in sessions {
            let label = session.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty else { continue }
            let key = label.lowercased()
            if found[key] == nil {
                // The newest block with this name decides its spelling and area.
                found[key] = Name(label: label, area: session.area, minutes: 0, last: session.start)
                order.append(key)
            }
            if lengths[key, default: []].count < 3 {
                lengths[key, default: []].append(session.minutes)
            }
        }
        var result: [Name] = []
        for key in order {
            guard var name = found[key] else { continue }
            if !query.isEmpty && (key == query || !key.contains(query)) { continue }
            let longest = lengths[key]?.max() ?? 0
            name.minutes = longest > 0 ? max(5, min(180, Int((Double(longest) / 5).rounded()) * 5)) : 0
            result.append(name)
            if result.count >= limit { break }
        }
        return result
    }

    /// How long a chip's block runs: the name's usual length, or the usual focus length.
    static func minutes(for name: Name) -> Int {
        let usual = AppStore.shared.data.settings.focusMinutes
        let useLast = UserDefaults.standard.object(forKey: lengthKey) as? Bool ?? true
        return useLast && name.minutes > 0 ? name.minutes : usual
    }

    /// Starts the block again with its name and area, kept for the whole block (like ⌘K's row).
    static func start(_ name: Name) {
        let timer = FocusTimer.shared
        guard !timer.isActive else { return }
        let memory = FocusAreaMemory.shared
        memory.choose(name.area)
        memory.holdForBlock()
        timer.label = name.label
        timer.start(minutes: minutes(for: name))
    }

    static func whenText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "today" }
        if calendar.isDateInYesterday(date) { return "yesterday" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 0
        return "\(days) days ago"
    }
}

/// The chips, shown under the name field in the menu bar panel while the timer is idle.
struct MenuBarRecentNamesRow: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var timer = FocusTimer.shared
    @AppStorage(MenuBarFocusName.key) private var nameOn = true
    @AppStorage(MenuBarRecentNames.onKey) private var isOn = true
    @AppStorage(MenuBarRecentNames.countKey) private var count = 4
    @AppStorage(MenuBarRecentNames.lengthKey) private var useLast = true

    var body: some View {
        // While "tonight" is typed, the runs that end tonight show instead (MenuBarTonightNamesRow).
        if nameOn && isOn && !timer.isActive && timer.phase == .focus && !MenuBarTonightNames.asks(timer.label) {
            let _ = (store.data.focus.count, useLast)
            let names = MenuBarRecentNames.names(limit: count, matching: timer.label)
            if !names.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(names) { name in
                        chip(name)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: names.map(\.id))
            }
        }
    }

    private func chip(_ name: MenuBarRecentNames.Name) -> some View {
        let minutes = MenuBarRecentNames.minutes(for: name)
        let color = name.area?.color ?? Color.secondary
        return Button {
            MenuBarRecentNames.start(name)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                Text(name.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text("\(minutes)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .padding(.horizontal, 8)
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

/// The switches, in Settings, General, "Focus timer", under "Name the next block".
struct MenuBarRecentNamesSettings: View {
    @AppStorage(MenuBarFocusName.key) private var nameOn = true
    @AppStorage(MenuBarRecentNames.onKey) private var isOn = true
    @AppStorage(MenuBarRecentNames.countKey) private var count = 4
    @AppStorage(MenuBarRecentNames.lengthKey) private var useLast = true

    var body: some View {
        if nameOn {
            Toggle("Recent names under it, one click to start again", isOn: $isOn)
                .help("Your last few block names show as little chips under the name field, each in its area's colour. A click starts that block again with the same name and area. While you type, they narrow to the names that match.")
            if isOn {
                Picker("How many", selection: $count) {
                    ForEach([3, 4, 5, 6], id: \.self) { n in
                        Text("\(n)").tag(n)
                    }
                }
                Toggle("Use the length from last time", isOn: $useLast)
                    .help("On: a chip runs as long as that name usually does (the longest of its last three blocks). Off: every chip uses your usual focus length.")
            }
        }
    }
}

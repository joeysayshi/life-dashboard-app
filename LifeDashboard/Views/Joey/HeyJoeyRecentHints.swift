import SwiftUI

// MARK: - Recent names on the Hey Joey screen

/// Recent names on the Hey Joey screen (23 Nov): when "Hey Joey" wakes up and the orb drops in at the
/// top of the screen, the card shows your last two focus block names as little hints under
/// "Go ahead…": Say “start essay again”, each with a dot in its area's colour and its usual length.
/// Saying one goes to Joey's focus_again tool (FocusAgainJoey), which starts that block again with the
/// same name, area and usual length. The hints go as soon as you start talking.
///
/// Same list as the menu bar panel's, welcome screen's and Focus screen's chips, ⌘K's "Start again" rows
/// and Joey's focus_again (FocusAgainJoey.recent, "Streak saver" blocks skipped), so they all agree.
/// Only shown while no focus block is running or paused (Joey won't start a second one), and only while
/// "Joey can start a recent block again" is on. The card is click-through, so the hints are words to
/// say, not buttons. Never shown while Tap In is Away (the card itself isn't).
///
/// Switches: Settings, Joey, Voice, under "Show Joey on screen": "Show recent focus blocks as things to
/// say" (UserDefaults heyjoey.recentHints, on) and "How many" 1/2/3 (heyjoey.recentHintsCount, 2).
/// Nothing new is saved or sent.
@MainActor
enum HeyJoeyRecentHints {
    static let key = "heyjoey.recentHints"
    static let countKey = "heyjoey.recentHintsCount"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var count: Int {
        let saved = UserDefaults.standard.object(forKey: countKey) as? Int ?? 2
        return max(1, min(3, saved))
    }

    /// The names to suggest right now, newest first, or none.
    static func names() -> [MenuBarRecentNames.Name] {
        guard isOn, FocusAgainJoey.isOn, !FocusTimer.shared.isActive else { return [] }
        return FocusAgainJoey.recent(limit: count)
    }

    /// What to say for a name: “start essay again”.
    static func phrase(_ name: MenuBarRecentNames.Name) -> String {
        "start \(name.label.trimmingCharacters(in: .whitespacesAndNewlines)) again"
    }
}

/// The hints under "Go ahead…" on the Hey Joey card.
struct HeyJoeyRecentHintsRow: View {
    @ObservedObject private var store = AppStore.shared
    @ObservedObject private var timer = FocusTimer.shared
    @AppStorage(HeyJoeyRecentHints.key) private var isOn = true
    @AppStorage(HeyJoeyRecentHints.countKey) private var count = 2

    var body: some View {
        let _ = (store.data.focus.count, timer.isActive, isOn, count)
        let names = HeyJoeyRecentHints.names()
        if !names.isEmpty {
            HStack(spacing: 6) {
                Text("Say")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(names) { name in
                    hint(name)
                }
            }
            .padding(.top, 2)
            .transition(.opacity)
            .accessibilityElement(children: .combine)
        }
    }

    private func hint(_ name: MenuBarRecentNames.Name) -> some View {
        let color = name.area?.color ?? Color.secondary
        let minutes = FocusAgainJoey.minutes(for: name)
        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text("\u{201C}\(HeyJoeyRecentHints.phrase(name))\u{201D}")
                .lineLimit(1)
                .truncationMode(.middle)
            Text("\(minutes) min")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.25)))
        .frame(maxWidth: 220, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("Say start \(name.label) again, \(minutes) minutes, \(name.area?.title ?? "no area")")
    }
}

/// The switches, in Settings, Joey, Voice, under "Show Joey on screen".
struct HeyJoeyRecentHintsSettings: View {
    @AppStorage(HeyJoeyRecentHints.key) private var isOn = true
    @AppStorage(HeyJoeyRecentHints.countKey) private var count = 2
    @AppStorage(FocusAgainJoey.key) private var joeyAgain = true

    var body: some View {
        Toggle("Show recent focus blocks as things to say (\u{201C}start essay again\u{201D})", isOn: $isOn)
            .help("When \u{201C}Hey Joey\u{201D} wakes up, the card at the top of the screen shows your last focus block names. Say one and Joey starts that block again. Hidden while a block is running.")
        if isOn {
            Picker("How many", selection: $count) {
                Text("1").tag(1)
                Text("2").tag(2)
                Text("3").tag(3)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 220)
            if !joeyAgain {
                Text("Needs \u{201C}Joey can start a recent block again\u{201D} on, in Settings, Search, \u{201C}Focus from the search box\u{201D}.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

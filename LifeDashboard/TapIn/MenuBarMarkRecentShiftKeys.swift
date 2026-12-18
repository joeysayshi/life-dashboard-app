import SwiftUI
import AppKit

// MARK: - Shift-M / Shift-N for this time away in the menu bar strip

/// Shift-M / Shift-N for this time away too (daily feature, 7 Dec, second; the top idea on the list
/// that this task can reach). With the menu bar strip's keys on (TapIn/MenuBarAnswerKeys.swift),
/// Shift-M and Shift-N already answer every older photo in one go (TapIn/MenuBarMarkOlderKeys.swift,
/// TapIn/MenuBarMarkOlderNotMeKey.swift). This gives this time away's photos the same keys, so the
/// "This time away: All me · None were me" links (TapIn/MenuBarMarkRecent.swift) work from the
/// keyboard as well:
///   - Shift-M answers "Me" for every photo taken since you last left with no answer yet,
///   - Shift-N answers "Not me" for all of them.
/// While an older photo is waiting and that letter's older-photos key is on, the older photos keep
/// Shift-M / Shift-N (as before); once they're cleared (or that key is off) the letter moves on to
/// this time away's photos. Z undoes it like the line's Undo (TapIn/MenuBarMarkRecentKey.swift lets Z
/// do that while this is on, too). The keys hint under the strip shows "⇧M All me" and
/// "⇧N None were me" whenever the keys would act here.
///
/// It goes through MenuBarMarkRecent.markAll and .undo, so the same rules hold: only while home with
/// the "Not me" labels on, only this time away's photos with no answer yet, and it's all just labels.
/// The keys only count while the strip is showing and the menu bar panel is in front, never while
/// typing in a box, and never with ⌘, ⌥ or ⌃ held (the same checks as M, N and Z). The lock, the
/// password, the face check, the tokens, the alerts and the phone check are untouched, and nothing
/// new is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.markRecentShiftKeys (Settings,
/// General, "Menu bar panel", under the "Z undoes this time away's…" checkbox; shown once this time
/// away's links and the strip's keys are on).
@MainActor
enum MenuBarMarkRecentShiftKeys {
    nonisolated static let key = "tapIn.menuBar.markRecentShiftKeys"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false)
            && MenuBarMarkRecent.isOn && MenuBarAnswerKeys.isOn
    }

    /// True when the older photos' key for this letter would answer something, so it keeps the key.
    static func olderTakes(_ letter: String, waiting: [TapIn.Sighting]) -> Bool {
        let olderKeyOn = letter == "m" ? MenuBarMarkOlderKeys.isOn : MenuBarMarkOlderNotMeKey.isOn
        return olderKeyOn && waiting.contains { MenuBarAnswerBacklog.isOlder($0) }
    }

    /// Called by MenuBarAnswerKeys once it knows the strip is open, the panel is in front and you're
    /// home, before the older photos' keys. Returns true when the key was used here, false to let the
    /// older photos' keys or the single M / N have it.
    static func handle(key: String, shift: Bool, waiting: [TapIn.Sighting]) -> Bool {
        guard isOn, shift, key == "m" || key == "n" else { return false }
        if olderTakes(key, waiting: waiting) { return false }
        let model = MenuBarMarkRecent.shared
        // Nothing from this time away waiting: leave the key alone, as it was before.
        guard !model.waitingRecent().isEmpty else { return false }
        model.markAll(as: key == "m" ? .me : .notMe)
        return true
    }
}

/// "⇧M All me · ⇧N None were me" in the keys hint under the strip, while one of this time away's
/// photos is waiting and the keys would answer it.
struct MenuBarMarkRecentShiftKeysHint: View {
    let waiting: [TapIn.Sighting]
    @AppStorage(MenuBarMarkRecentShiftKeys.key) private var isOn = false
    @AppStorage(MenuBarMarkRecent.key) private var recentOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        if isOn && recentOn && notMeOn && waiting.contains(where: { MenuBarMarkRecent.isRecent($0) }) {
            let one = waiting.filter { MenuBarMarkRecent.isRecent($0) }.count == 1
            if !MenuBarMarkRecentShiftKeys.olderTakes("m", waiting: waiting) {
                pair("\u{21E7}M", one ? "It was me" : "All me")
            }
            if !MenuBarMarkRecentShiftKeys.olderTakes("n", waiting: waiting) {
                pair("\u{21E7}N", one ? "It wasn\u{2019}t me" : "None were me")
            }
        }
    }

    private func pair(_ letter: String, _ title: String) -> some View {
        HStack(spacing: 3) {
            Text(letter)
                .font(.caption2.monospaced().weight(.semibold))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08)))
            Text(title)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .help("Shift-M answers \u{201C}Me\u{201D} and Shift-N \u{201C}Not me\u{201D} for every photo from this time away with no answer yet, like the \u{201C}All me\u{201D} / \u{201C}None were me\u{201D} links. Z undoes it.")
        .transition(.opacity)
    }
}

// MARK: - Settings

/// The checkbox under "Z undoes this time away's…" (Settings, General, "Menu bar panel"). Shown once
/// this time away's links and the strip's keys are on.
struct MenuBarMarkRecentShiftKeysSettings: View {
    @AppStorage(MenuBarMarkRecentShiftKeys.key) private var isOn = false
    @AppStorage(MenuBarMarkRecent.key) private var recentOn = false
    @AppStorage(MenuBarAnswerKeys.key) private var keysOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn && stripOn && recentOn && keysOn {
            Toggle("Shift-M / Shift-N for this time away\u{2019}s \u{201C}All me\u{201D} / \u{201C}None were me\u{201D}, Z to undo it", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("While the strip is open in the menu bar panel, Shift-M answers \u{201C}Me\u{201D} and Shift-N \u{201C}Not me\u{201D} for every photo since you last left with no answer yet. Older photos keep these keys while they\u{2019}re waiting, if their own keys are on. Only labels; the lock and alerts are unchanged.")
        }
    }
}

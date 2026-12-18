import SwiftUI
import AppKit

// MARK: - Z for this time away's "All me" / "None were me" in the menu bar strip

/// Z for this time away's "All me" / "None were me" too (daily feature, 7 Dec; the top idea on the
/// list that this task can reach). With the menu bar strip's keys on (TapIn/MenuBarAnswerKeys.swift),
/// Z already undoes a single M / N answer, and Shift-M / Shift-N's bulk answer for older photos
/// (TapIn/MenuBarMarkOlderKeys.swift, TapIn/MenuBarMarkOlderNotMeKey.swift). This lets Z undo the
/// "This time away: All me · None were me" links too (TapIn/MenuBarMarkRecent.swift), so a slip of
/// the mouse can be taken back from the keyboard, exactly like the line's Undo.
///
/// Z always undoes whichever came last: this time away's bulk answer, the older photos' bulk answer
/// (when Z can undo that one) or a single M / N answer. Press Z again and it goes on to the one
/// before, while its Undo is still open. A small "Z" key sits beside the line's Undo while this is on.
///
/// It goes through MenuBarMarkRecent.undo, so the same rules hold: only while home, and only photos
/// still marked that way get their answer taken off; it's all just labels. The key only counts while
/// the strip is showing and the menu bar panel is in front, never while typing in a box, and never
/// with ⌘, ⌥ or ⌃ held (the same checks as M, N and Z). The lock, the password, the face check, the
/// tokens, the alerts and the phone check are untouched, and nothing new is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.markRecentKey (Settings, General,
/// "Menu bar panel", under the "All me" / "None were me" for this time away checkbox; shown once that
/// and the strip's keys are on).
@MainActor
enum MenuBarMarkRecentKey {
    nonisolated static let key = "tapIn.menuBar.markRecentKey"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false)
            && MenuBarMarkRecent.isOn && MenuBarAnswerKeys.isOn
    }

    /// Called by MenuBarAnswerKeys once it knows the strip is open, the panel is in front and you're
    /// home, before the older photos' keys. Returns true when Z was used here, false to let the older
    /// photos' Z or the single answer's Z have it.
    static func handle(key: String, shift: Bool) -> Bool {
        // Also while Shift-M / Shift-N for this time away is on, since Z undoes those (TapIn/MenuBarMarkRecentShiftKeys.swift).
        guard isOn || MenuBarMarkRecentShiftKeys.isOn, key == "z" else { return false }
        let recent = MenuBarMarkRecent.shared
        guard !recent.lastMarked.isEmpty, let mine = recent.markedAt else { return false }
        // A single M / N answer given after it is undone first.
        if let single = MenuBarAnswerStrip.shared.last, single.date > mine { return false }
        // So is the older photos' bulk answer, when Z can undo that one.
        let older = MenuBarMarkOlder.shared
        let olderByZ = MenuBarMarkOlderKeys.isOn || MenuBarMarkOlderNotMeKey.isOn
        if olderByZ, !older.lastMarked.isEmpty, let theirs = older.markedAt, theirs > mine { return false }
        recent.undo()
        return true
    }
}

/// The small "Z" key beside "Marked 2 from this time away “Me” · Undo", while Z can undo it.
struct MenuBarMarkRecentKeyCap: View {
    @AppStorage(MenuBarMarkRecentKey.key) private var isOn = false
    @AppStorage(MenuBarAnswerKeys.key) private var keysOn = false
    // Shift-M / Shift-N for this time away is undone by Z too (TapIn/MenuBarMarkRecentShiftKeys.swift).
    @AppStorage(MenuBarMarkRecentShiftKeys.key) private var shiftOn = false

    var body: some View {
        if (isOn || shiftOn) && keysOn {
            Text("Z")
                .font(.caption2.monospaced().weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08)))
                .help("Z undoes this too, while the menu bar panel is in front.")
        }
    }
}

// MARK: - Settings

/// The checkbox under "“All me” and “None were me” for this time away’s photos" (Settings, General,
/// "Menu bar panel"). Shown once that and the strip's keys are on.
struct MenuBarMarkRecentKeySettings: View {
    @AppStorage(MenuBarMarkRecentKey.key) private var isOn = false
    @AppStorage(MenuBarMarkRecent.key) private var recentOn = false
    @AppStorage(MenuBarAnswerKeys.key) private var keysOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn && stripOn && recentOn && keysOn {
            Toggle("Z undoes this time away\u{2019}s \u{201C}All me\u{201D} / \u{201C}None were me\u{201D} too", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("While the strip is open in the menu bar panel, Z undoes whichever came last: this time away\u{2019}s bulk answer, the older photos\u{2019} one or a single M / N. Only labels; the lock and alerts are unchanged.")
        }
    }
}

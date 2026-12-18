import SwiftUI

// MARK: - One switch for this time away's answers in the menu bar strip

/// "Answer this time away from the menu bar" (daily feature, 7 Dec; the top idea on the list that this
/// task can reach). Answering every photo since you last left in one go, from the menu bar panel's strip,
/// came in three separate checkboxes in Settings, General, "Menu bar panel": the green "All me" / ember
/// "None were me" links at the top of the strip (TapIn/MenuBarMarkRecent.swift), Z to undo them
/// (TapIn/MenuBarMarkRecentKey.swift), and Shift-M / Shift-N for them (TapIn/MenuBarMarkRecentShiftKeys.swift).
/// The two key ones only show once the links and the strip's keys are ticked, so they were easy to miss.
/// This one checkbox ticks (or unticks) all three together, the same way "Answer the Seen photos from the
/// keyboard" (TapIn/WelcomeSeenAnswerKeysAll.swift) does on the welcome.
///
/// It keeps no setting of its own: it just reads and writes those three, so the separate checkboxes below
/// it still work for picking and choosing. When only some are on it shows the "–" (mixed) mark, and
/// clicking it then turns them all on. The keys still need "M, N and Z in that strip" on, as before; this
/// doesn't turn that on by itself. It only changes how photos can be labelled "Me" or "Not me": the lock,
/// the password, the face check, the tokens, the alerts and the phone check are untouched, and nothing is
/// stored or sent anywhere new.
///
/// Off at first (because all three are off at first). It sits right above "“All me” and “None were me”
/// for this time away’s photos" and, like that one, only shows once the "3 photos to check" line and the
/// "Me" / "Not me" strip are on.
struct MenuBarMarkRecentAllSettings: View {
    @AppStorage(MenuBarMarkRecent.key) private var linksOn = false
    @AppStorage(MenuBarMarkRecentKey.key) private var zOn = false
    @AppStorage(MenuBarMarkRecentShiftKeys.key) private var shiftOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn && stripOn {
            // Toggle(sources:) shows ticked when all three are on, "–" when some are, and sets them together.
            Toggle(sources: [$linksOn, $zOn, $shiftOn], isOn: \.self) {
                Label("Answer this time away from the menu bar (all three below at once)", systemImage: "keyboard.badge.ellipsis")
            }
            .toggleStyle(.checkbox)
            .help("Ticks the \u{201C}All me\u{201D} / \u{201C}None were me\u{201D} links for this time away at the top of the strip, Z to undo them and Shift-M / Shift-N together. Untick it to turn all three off. The keys need \u{201C}M, N and Z\u{201D} in the strip on. Only labels; the lock and alerts are unchanged.")
        }
    }
}

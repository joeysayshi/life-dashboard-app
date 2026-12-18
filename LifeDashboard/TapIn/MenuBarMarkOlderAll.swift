import SwiftUI

// MARK: - One switch for the older photos' answers in the menu bar strip

/// "Answer older photos from the menu bar" (daily feature, 7 Dec; the top idea on the list that this task
/// can reach). Answering every older photo in one go, from the menu bar panel's strip, came in four separate
/// checkboxes in Settings, General, "Menu bar panel": the green "All older ones were me" link under
/// "Older: 5" (TapIn/MenuBarMarkOlder.swift), Shift-M for it (TapIn/MenuBarMarkOlderKeys.swift), Shift-N for
/// "All older ones were not me" (TapIn/MenuBarMarkOlderNotMeKey.swift) and the ember "None were me" link
/// beside it (TapIn/MenuBarMarkOlderNotMeLink.swift). The last three only show once the first is ticked, so
/// they were easy to miss. This one checkbox ticks (or unticks) all four together, the same way "Answer this
/// time away from the menu bar" (TapIn/MenuBarMarkRecentAll.swift) does for this time away's photos.
///
/// It keeps no setting of its own: it just reads and writes those four, so the separate checkboxes below it
/// still work for picking and choosing. When only some are on it shows the "–" (mixed) mark, and clicking it
/// then turns them all on. The Shift keys still need "M, N and Z in that strip" on, as before; this doesn't
/// turn that on by itself. It only changes how photos can be labelled "Me" or "Not me": the lock, the
/// password, the face check, the tokens, the alerts and the phone check are untouched, and nothing is stored
/// or sent anywhere new.
///
/// Off at first (because all four are off at first). It sits right above "“All older ones were me” link
/// under “Older: 5”" and, like that one, only shows once the "3 photos to check" line, the "Me" / "Not me"
/// strip, the bigger look and the older photos in the strip are on.
struct MenuBarMarkOlderAllSettings: View {
    @AppStorage(MenuBarMarkOlder.key) private var linkOn = false
    @AppStorage(MenuBarMarkOlderKeys.key) private var shiftMOn = false
    @AppStorage(MenuBarMarkOlderNotMeKey.key) private var shiftNOn = false
    @AppStorage(MenuBarMarkOlderNotMeLink.key) private var notMeLinkOn = false
    @AppStorage(MenuBarAnswerBacklog.key) private var backlogOn = false
    @AppStorage(MenuBarAnswerPeek.key) private var peekOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn && stripOn && peekOn && backlogOn {
            // Toggle(sources:) shows ticked when all four are on, "–" when some are, and sets them together.
            Toggle(sources: [$linkOn, $notMeLinkOn, $shiftMOn, $shiftNOn], isOn: \.self) {
                Label("Answer older photos from the menu bar (all four below at once)", systemImage: "keyboard.badge.ellipsis")
            }
            .toggleStyle(.checkbox)
            .help("Ticks the \u{201C}All older ones were me\u{201D} link, its \u{201C}None were me\u{201D} link and their Shift-M / Shift-N keys together. Untick it to turn all four off. The keys need \u{201C}M, N and Z\u{201D} in the strip on. Only labels; the lock and alerts are unchanged.")
        }
    }
}

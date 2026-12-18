import SwiftUI

// MARK: - One switch for the Seen photos' answer keys

/// "Answer the Seen photos from the keyboard" (daily feature, 7 Dec; the top idea on the list that this
/// task can reach). Answering every photo from this time away in one go came in two separate
/// checkboxes: the green "All me" / ember "None were me" links over the welcome's Seen row
/// (TapIn/WelcomeSeenMarkAll.swift), and their Shift-M / Shift-N / Z keys
/// (TapIn/WelcomeSeenMarkAllKeys.swift), which only shows once the links are ticked. This one checkbox
/// ticks (or unticks) both together, the same way "Clear the Seen photos from the keyboard"
/// (TapIn/WelcomeSeenKeysAll.swift) does for the Return keys.
///
/// It keeps no setting of its own: it just reads and writes those two, so the separate checkboxes
/// below it still work for picking and choosing. When only one is on it shows the "–" (mixed) mark,
/// and clicking it then turns both on. It only changes how the Seen photos can be labelled "Me" or
/// "Not me": the lock, the password, the face check, the tokens, the alerts and the phone check are
/// untouched, and nothing is stored or sent anywhere new.
///
/// Off at first (because both are off at first). It sits on the Tap In screen, "Customise the welcome
/// screen", under "Photos of who was seen, first thing", right above "“All me” and “None were me”
/// over the photos". Like those two, it only shows once "Me / Not me" under each photo is on.
struct WelcomeSeenAnswerKeysAllSettings: View {
    @AppStorage(WelcomeSeenMarkAll.key) private var linksOn = false
    @AppStorage(WelcomeSeenMarkAllKeys.key) private var keysOn = false

    var body: some View {
        // Toggle(sources:) shows ticked when both are on, "–" when one is, and sets them together.
        Toggle(sources: [$linksOn, $keysOn], isOn: \.self) {
            Label("Answer the Seen photos from the keyboard (both below at once)", systemImage: "keyboard.badge.ellipsis")
        }
        .toggleStyle(.checkbox)
        .help("Ticks the \u{201C}All me\u{201D} / \u{201C}None were me\u{201D} links over the photos and their Shift-M / Shift-N / Z keys together. Untick it to turn both off. The separate checkboxes below still work on their own. Only labels; the lock and alerts are unchanged.")
    }
}

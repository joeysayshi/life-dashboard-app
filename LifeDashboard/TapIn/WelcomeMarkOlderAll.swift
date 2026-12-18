import SwiftUI

// MARK: - One switch for answering the welcome's older photos

/// "Answer older photos from the welcome" (daily feature, 7 Dec; the top idea on the list that this
/// task can reach). Answering every photo the welcome's "2 older photos to check" link counts came in
/// two separate checkboxes under that link's switch: Shift-M / Shift-N / Z for them
/// (TapIn/WelcomeMarkOlderKeys.swift), and the clickable green "All me" / ember "None were me" links
/// beside it (TapIn/WelcomeMarkOlderLinks.swift). This one checkbox ticks (or unticks) both together,
/// the same way "Answer the Seen photos from the keyboard" (TapIn/WelcomeSeenAnswerKeysAll.swift) does
/// for the Seen row.
///
/// It keeps no setting of its own: it just reads and writes those two, so the separate checkboxes
/// below it still work for picking and choosing. When only one is on it shows the "–" (mixed) mark,
/// and clicking it then turns both on. It only changes how older photos can be labelled "Me" or
/// "Not me": the lock, the password, the face check, the tokens, the alerts and the phone check are
/// untouched, and nothing is stored or sent anywhere new.
///
/// Off at first (because both are off at first). It sits on the Tap In screen, "Customise the welcome
/// screen", under the "2 older photos to check" link switch, right above "Keys for these too…", and
/// like those two only shows once that link is on.
struct WelcomeMarkOlderAllSettings: View {
    @AppStorage(WelcomeMarkOlderKeys.key) private var keysOn = false
    @AppStorage(WelcomeMarkOlderLinks.key) private var linksOn = false

    var body: some View {
        // Toggle(sources:) shows ticked when both are on, "–" when one is, and sets them together.
        Toggle(sources: [$linksOn, $keysOn], isOn: \.self) {
            Label("Answer older photos from the welcome (both below at once)", systemImage: "keyboard.badge.ellipsis")
        }
        .toggleStyle(.checkbox)
        .help("Ticks the clickable \u{201C}All me\u{201D} / \u{201C}None were me\u{201D} links beside \u{201C}2 older photos to check\u{201D} and their Shift-M / Shift-N / Z keys together. Untick it to turn both off. The separate checkboxes below still work on their own. Only labels; the lock and alerts are unchanged.")
    }
}

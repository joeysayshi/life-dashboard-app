import SwiftUI

// MARK: - One switch for the Seen row's Return keys

/// "Clear the Seen photos from the keyboard" (daily feature, 7 Dec; the top idea on the list that this
/// task can reach). Finishing the welcome's Seen photos with Return came in three separate checkboxes:
/// Return for "Done" once every photo has an answer (TapIn/WelcomeSeenDoneKey.swift), then Return
/// again to close the welcome (TapIn/WelcomeSeenCloseKey.swift), and clicking "Done" counting too
/// (TapIn/WelcomeSeenClickClose.swift). Each one only shows once the one before it is ticked, so they
/// had to be found one by one. This one checkbox ticks (or unticks) all three together.
///
/// It keeps no setting of its own: it just reads and writes those three, so the separate checkboxes
/// below it still work for picking and choosing. When only some of them are on it shows the "–"
/// (mixed) mark, and clicking it then turns all three on. It only changes which keys put the Seen row
/// away and close the welcome: the lock, the password, the face check, the tokens, the alerts and the
/// phone check are untouched, and nothing is stored or sent anywhere new.
///
/// Off at first (because all three are off at first). It sits on the Tap In screen, "Customise the
/// welcome screen", under "Photos of who was seen, first thing", right above "Return for "Done"".
/// Like those three, it only shows once "Me / Not me" under each photo is on.
struct WelcomeSeenKeysAllSettings: View {
    @AppStorage(WelcomeSeenDoneKey.key) private var doneKeyOn = false
    @AppStorage(WelcomeSeenCloseKey.key) private var closeKeyOn = false
    @AppStorage(WelcomeSeenClickClose.key) private var clickCloseOn = false

    var body: some View {
        // Toggle(sources:) shows ticked when all are on, "–" when some are, and sets them all together.
        Toggle(sources: [$doneKeyOn, $closeKeyOn, $clickCloseOn], isOn: \.self) {
            Label("Clear the Seen photos from the keyboard (all three below at once)", systemImage: "keyboard")
        }
        .toggleStyle(.checkbox)
        .help("Ticks Return for \u{201C}Done\u{201D}, then Return again to close the welcome, and clicking \u{201C}Done\u{201D} counts too, all together. Untick it to turn all three off. The separate checkboxes below still work on their own.")
    }
}

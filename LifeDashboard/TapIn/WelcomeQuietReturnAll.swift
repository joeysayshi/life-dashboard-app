import SwiftUI

// MARK: - One switch for all the quiet-welcome Return bits

/// "Use Return to close the welcome" (daily feature, 7 Dec; the top idea on the list that this task
/// can reach). Return closing a quiet welcome came in three separate checkboxes: Return itself
/// (TapIn/WelcomeQuietReturn.swift), the faint "↩ Close" under the greeting
/// (TapIn/WelcomeQuietReturnHint.swift) and "Return closes it." on the grey line at the bottom
/// (TapIn/WelcomeQuietReturnHintLine.swift). The two hints only show once the first is ticked, so
/// they had to be found one by one. This one checkbox ticks (or unticks) all three together.
///
/// It keeps no setting of its own: it just reads and writes those three, so the separate checkboxes
/// below it still work for picking and choosing. When only some of them are on it shows the "–"
/// (mixed) mark, and clicking it then turns all three on. It only changes how the welcome closes and
/// what its hints say: the lock, the password, the face check, the tokens, the alerts and the phone
/// check are untouched, and nothing is stored or sent anywhere new.
///
/// Off at first (because all three are off at first). It sits on the Tap In screen, "Customise the
/// welcome screen", right above "Return closes the welcome when there are no photos to check".
struct WelcomeQuietReturnAllSettings: View {
    @AppStorage(WelcomeQuietReturn.key) private var returnOn = false
    @AppStorage(WelcomeQuietReturnHint.key) private var hintOn = false
    @AppStorage(WelcomeQuietReturnHintLine.key) private var hintLineOn = false

    var body: some View {
        // Toggle(sources:) shows ticked when all are on, "–" when some are, and sets them all together.
        Toggle(sources: [$returnOn, $hintOn, $hintLineOn], isOn: \.self) {
            Label("Use Return to close the welcome (all three below at once)", systemImage: "return.left")
        }
        .toggleStyle(.checkbox)
        .help("Ticks Return closes a quiet welcome, the faint \u{201C}\u{21A9} Close\u{201D} under the greeting and \u{201C}Return closes it.\u{201D} on the grey line together. Untick it to turn all three off. The separate checkboxes below still work on their own.")
    }
}

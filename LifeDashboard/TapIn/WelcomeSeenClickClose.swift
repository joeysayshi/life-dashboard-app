import SwiftUI
import AppKit

// MARK: - Clicking "Done" counts too

/// Clicking "Done" arms the second Return as well (daily feature, 7 Dec; the top idea on the list
/// that this task can reach). Until now only pressing Return to put the welcome's Seen photos away
/// (TapIn/WelcomeSeenDoneKey.swift) brought up the "Photos put away · ↩ Close" hint
/// (TapIn/WelcomeSeenCloseKey.swift). With this on, clicking the row's green "Done" does the same:
/// the hint shows where the row was for a few seconds, and Return (or Enter on the number pad) in
/// that time closes the welcome, like Esc. So you can answer with the mouse, click "Done", then
/// close the welcome from the keyboard without reaching for Esc.
///
/// It uses the same second Return, so all of that one's care still applies: it only works for a few
/// seconds, never while typing in a box, never with ⌘, ⌥ or ⌃ held, never with the bigger look open,
/// and only while you're home. Closing the welcome is all it does: the lock, the password, the face
/// check, the tokens, the alerts and the phone check are untouched, and nothing new is stored or sent.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.seenPhotos.clickArmsClose (the
/// checkbox on the Tap In screen, "Customise the welcome screen", under "Then Return again to close
/// the welcome"). Needs that one switched on, since this only arms it.
@MainActor
enum WelcomeSeenClickClose {
    nonisolated static let key = "tapIn.welcome.seenPhotos.clickArmsClose"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false) && WelcomeSeenCloseKey.isOn
    }

    /// Called by the Seen row right after a click on "Done" put it away.
    static func afterClick() {
        guard isOn, TapIn.shared.state == .home else { return }
        // The same as after Return: give the welcome its usual time, then arm the second Return.
        WelcomeWindow.shared.stayOpen()
        WelcomeSeenCloseKey.shared.arm()
    }
}

// MARK: - Settings

/// The checkbox under "Then Return again to close the welcome" (TapIn/WelcomeSeenPhotos.swift).
struct WelcomeSeenClickCloseSettings: View {
    @AppStorage(WelcomeSeenClickClose.key) private var isOn = false

    var body: some View {
        Toggle("Clicking \u{201C}Done\u{201D} counts too", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("After clicking the Seen row's green \u{201C}Done\u{201D}, the same \u{201C}\u{21A9} Close\u{201D} hint shows for \(WelcomeSeenCloseKey.seconds) seconds, and Return closes the welcome like Esc. Never while typing or with the bigger look open.")
    }
}

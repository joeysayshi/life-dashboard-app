import SwiftUI
import AppKit

// MARK: - Return for "Done" on the welcome's Seen photos

/// Return puts the Seen row away (daily feature, 7 Dec; the top idea on the list that this task
/// can reach). Once every photo in the welcome's Seen row has a "Me" or "Not me" answer, the row's
/// header shows "All checked" and a green "Done" button (TapIn/WelcomeSeenPhotos.swift). With this
/// on, Return (or Enter on the number pad) does the same as clicking "Done", so a whole time away
/// can be checked and put away from the keyboard: Shift-M or Shift-N (or M and N in the bigger
/// look), then Return. While it's on, "Done" carries a small "↩" key cap.
///
/// Return only counts while "Done" is actually showing: the Seen row is on screen, every photo in
/// it is answered, and the bigger look is closed. It never counts while typing in a box (the
/// welcome's key handler hands keys to the box first, so Return still sends a Quick capture or an
/// Ask Joey question), never with ⌘, ⌥ or ⌃ held, and never on a held-down key repeat. "Done" only
/// hides the row for this welcome: the photos stay in Visitor history with your answers. The
/// welcome only shows after you've tapped in, so the lock, the password, the face check, the
/// tokens, the alerts and the phone check are untouched, and nothing new is stored or sent.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.seenPhotos.doneKey (the checkbox on
/// the Tap In screen, "Customise the welcome screen", under "Ask “Me / Not me” under each photo").
/// Needs "Me / Not me" switched on, since "Done" only shows once everything has an answer.
@MainActor
final class WelcomeSeenDoneKey: ObservableObject {
    static let shared = WelcomeSeenDoneKey()
    nonisolated static let key = "tapIn.welcome.seenPhotos.doneKey"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false)
            && WelcomeSeenPhotos.isOn && SeenPhotoAnswers.isOn
    }

    /// What "Done" does, set by the Seen row only while its "Done" button is showing, and let go
    /// as soon as it isn't (or the row goes). Memory only.
    private var putAway: (() -> Void)? = nil

    private init() {}

    /// The Seen row says whether "Done" is showing, and what it does.
    func offer(_ action: (() -> Void)?) {
        putAway = action
    }

    /// Called by the welcome window's key handler (TapIn/TapInWindows.swift), after the bigger look
    /// and the Shift-M / Shift-N keys. That handler has already checked it's the welcome window and
    /// that you're not typing. Returns true when Return was used here.
    func handle(_ event: NSEvent) -> Bool {
        // 36 is Return, 76 is Enter on the number pad.
        guard event.keyCode == 36 || event.keyCode == 76 else { return false }
        guard Self.isOn, TapIn.shared.state == .home, let putAway else { return false }
        let held = event.modifierFlags.intersection([.command, .option, .control])
        guard held.isEmpty else { return false }
        // The bigger look keeps its own keys while it's open.
        if WelcomeBigLook.shared.isOpen { return false }
        if !event.isARepeat {
            self.putAway = nil
            putAway()
            WelcomeWindow.shared.stayOpen()
            // A second Return can close the welcome for a few seconds (TapIn/WelcomeSeenCloseKey.swift).
            WelcomeSeenCloseKey.shared.arm()
        }
        return true
    }
}

// MARK: - Settings

/// The checkbox under "Ask “Me / Not me” under each photo" (TapIn/WelcomeSeenPhotos.swift).
struct WelcomeSeenDoneKeySettings: View {
    @AppStorage(WelcomeSeenDoneKey.key) private var isOn = false

    var body: some View {
        Toggle("Return for \u{201C}Done\u{201D} once every photo has an answer", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("When every Seen photo on the welcome is answered \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}, Return puts the row away like the \u{201C}Done\u{201D} button. The photos stay in Visitor history. Never while typing or with the bigger look open.")
    }
}

import SwiftUI
import AppKit

// MARK: - Return closes the welcome when nobody was seen

/// Return closes a quiet welcome (daily feature, 7 Dec; the top idea on the list that this task can
/// reach). When you tap in and there are no Seen photos on the welcome (nobody was seen while you
/// were out, or the Seen photos are switched off) and no "older photos to check" link is waiting,
/// there's nothing to answer, so Return (or Enter on the number pad) closes the welcome straight
/// away, the same as Esc. When there are photos to check, Return goes back to its usual jobs:
/// "Done" on the Seen row, then a second Return to close (TapIn/WelcomeSeenDoneKey.swift and
/// TapIn/WelcomeSeenCloseKey.swift).
///
/// It's careful about a few things. It never counts while typing in a box (the welcome's key
/// handler hands keys to the box first, so Return still sends a Quick capture or an Ask Joey
/// question), never with ⌘, ⌥ or ⌃ held, never with the bigger look open, and never on a held-down
/// key repeat. It also ignores Return for the first second after the welcome appears, so the Return
/// that finished typing your password on the Away lock can't close the welcome before you see it.
/// Closing the welcome is all it does: the welcome only shows after you've tapped in, so the lock,
/// the password, the face check, the tokens, the alerts and the phone check are untouched, and
/// nothing new is stored or sent.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.quietReturn (the checkbox on the
/// Tap In screen, "Customise the welcome screen", under the "2 older photos to check" settings).
@MainActor
final class WelcomeQuietReturn {
    static let shared = WelcomeQuietReturn()
    nonisolated static let key = "tapIn.welcome.quietReturn"

    /// How long after the welcome appears Return is ignored.
    static let settle: TimeInterval = 1

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// The photos the welcome's Seen row is showing (empty when nobody was seen), and when the
    /// welcome appeared. Set by WelcomeView when it shows, cleared when it goes. Memory only.
    private var seen: [TapIn.Sighting] = []
    private var openedAt: Date? = nil

    private init() {}

    /// Called by WelcomeView when it appears.
    func prepare(seen: [TapIn.Sighting]) {
        self.seen = seen
        openedAt = Date()
    }

    /// Called by WelcomeView when it goes.
    func forget() {
        seen = []
        openedAt = nil
    }

    /// True while the "2 older photos to check" link has something to show
    /// (the same count as TapIn/WelcomeOlderUnchecked.swift).
    private var olderWaiting: Bool {
        guard UserDefaults.standard.bool(forKey: WelcomeOlderUnchecked.key), VisitorNotMe.isOn else { return false }
        return WelcomeOlderUnchecked.count(TapIn.shared.sightings, leavingOut: seen) > 0
    }

    /// Called by the welcome window's key handler (TapIn/TapInWindows.swift), after the Seen row's
    /// Return keys and before Escape. That handler has already checked it's the welcome window and
    /// that you're not typing. Returns true when Return was used here.
    func handle(_ event: NSEvent) -> Bool {
        // 36 is Return, 76 is Enter on the number pad.
        guard event.keyCode == 36 || event.keyCode == 76 else { return false }
        guard Self.isOn, TapIn.shared.state == .home, let openedAt else { return false }
        let held = event.modifierFlags.intersection([.command, .option, .control])
        guard held.isEmpty else { return false }
        // Only when there's nothing to check: no Seen row, no older photos waiting.
        guard seen.isEmpty, !olderWaiting else { return false }
        // The bigger look keeps its own keys while it's open.
        if WelcomeBigLook.shared.isOpen { return false }
        // The Return that finished the password, or one still held down: swallow it, don't close.
        if event.isARepeat || Date().timeIntervalSince(openedAt) < Self.settle { return true }
        WelcomeWindow.shared.hide()
        return true
    }
}

// MARK: - Settings

/// The checkbox under the "2 older photos to check" settings (TapIn/WelcomeLayout.swift).
struct WelcomeQuietReturnSettings: View {
    @AppStorage(WelcomeQuietReturn.key) private var isOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $isOn) {
                Label("Return closes the welcome when there are no photos to check", systemImage: "return")
            }
            .help("When nobody was seen while you were out and no older photos are waiting, Return closes the welcome straight away, like Esc. Never while typing, and not in the first second, so the Return from your password doesn't close it.")
            // A faint "↩ Close" under the greeting while this is ready (TapIn/WelcomeQuietReturnHint.swift).
            if isOn {
                VStack(alignment: .leading, spacing: 4) {
                    WelcomeQuietReturnHintSettings()
                    // "Return closes it." on the grey line at the bottom (TapIn/WelcomeQuietReturnHintLine.swift).
                    WelcomeQuietReturnHintLineSettings()
                }
                .padding(.leading, 28)
            }
        }
    }
}

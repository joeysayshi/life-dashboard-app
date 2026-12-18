import SwiftUI
import AppKit

// MARK: - "Return closes it." on the welcome's grey hint line

/// "Return closes it." on the welcome's hint line (daily feature, 7 Dec; the top idea on the list
/// that this task can reach). The grey line at the bottom of the welcome ("Esc or a click outside
/// goes to your desktop. …") lists the keys the welcome understands. When "Return closes the welcome
/// when there are no photos to check" is on (TapIn/WelcomeQuietReturn.swift) and there really is
/// nothing to check (no Seen photos from this time away and no "older photos to check" link), this
/// adds "Return closes it." to that line, so all the welcome's keys are written in one place.
///
/// It follows the same rules as Return itself and as the faint "↩ Close" under the greeting
/// (TapIn/WelcomeQuietReturnHint.swift): only while you're home, never while the bigger look is open,
/// and only after the same one-second pause Return waits for, so the line never promises something
/// Return won't do. If an older photo turns up as waiting, the words go away again. With the checkbox
/// off, the line is exactly as before. It's only words on a line: the lock, the password, the face
/// check, the tokens, the alerts and the phone check are untouched, and nothing is stored or sent.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.quietReturn.hintLine (the checkbox
/// on the Tap In screen, "Customise the welcome screen", under "Return closes the welcome when there
/// are no photos to check"). Needs that one switched on.
enum WelcomeQuietReturnHintLine {
    static let key = "tapIn.welcome.quietReturn.hintLine"
    /// What gets added to the end of the line.
    static let words = "  Return closes it."
}

/// The welcome's grey hint line (TapIn/WelcomeView.swift's "hint" section). Shows `base` as it
/// always has, plus "Return closes it." while Return would close a quiet welcome.
struct WelcomeHintLineText: View {
    /// The usual line: "Esc or a click outside goes to your desktop. …"
    let base: String
    /// The photos the welcome's Seen row is showing (empty when nobody was seen).
    let seen: [TapIn.Sighting]

    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @ObservedObject private var bigLook = WelcomeBigLook.shared
    @AppStorage(WelcomeQuietReturn.key) private var quietReturnOn = false
    @AppStorage(WelcomeQuietReturnHintLine.key) private var isOn = false
    @AppStorage(WelcomeOlderUnchecked.key) private var olderOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    /// Becomes true after the same pause Return waits for. Memory only.
    @State private var settled = false

    /// The same test as WelcomeQuietReturn: nothing on the Seen row, no older photos waiting.
    private var quiet: Bool {
        guard seen.isEmpty else { return false }
        // Watching answers and history (above) keeps this up to date as photos are answered.
        if olderOn, notMeOn, WelcomeOlderUnchecked.count(tapIn.sightings, leavingOut: seen) > 0 {
            return false
        }
        return true
    }

    /// True while Return would close the welcome, so the line can say so.
    private var showsReturn: Bool {
        isOn && quietReturnOn && settled && tapIn.state == .home && !bigLook.isOpen && quiet
    }

    var body: some View {
        Text(base + (showsReturn ? WelcomeQuietReturnHintLine.words : ""))
            .animation(.easeOut(duration: 0.3), value: showsReturn)
            .task {
                // Return ignores the first second (the Return from your password), so the words wait too.
                try? await Task.sleep(for: .seconds(WelcomeQuietReturn.settle))
                settled = true
            }
    }
}

// MARK: - Settings

/// The checkbox under "Return closes the welcome when there are no photos to check"
/// (TapIn/WelcomeQuietReturn.swift), below the "↩ Close" under the greeting.
struct WelcomeQuietReturnHintLineSettings: View {
    @AppStorage(WelcomeQuietReturnHintLine.key) private var isOn = false

    var body: some View {
        Toggle("Add \u{201C}Return closes it.\u{201D} to the grey line at the bottom when Return would close it", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("When there are no photos to check, the welcome's grey hint line (\u{201C}Esc or a click outside goes to your desktop\u{2026}\u{201D}) also says \u{201C}Return closes it.\u{201D}, after the same one-second pause Return waits for.")
    }
}

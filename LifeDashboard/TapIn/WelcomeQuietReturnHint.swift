import SwiftUI
import AppKit

// MARK: - "↩ Close" under the greeting on a quiet welcome

/// A small "↩ Close" key cap on a quiet welcome (daily feature, 7 Dec; Joey's top idea on the list).
/// When "Return closes the welcome when there are no photos to check" is on (TapIn/WelcomeQuietReturn.swift)
/// and there really is nothing to check (no Seen photos from this time away and no "older photos to
/// check" link), a faint "↩ Close" shows under the greeting, so it's clear what Return will do.
///
/// It follows the same rules as Return itself: it only shows while you're home, never while the
/// bigger look is open, and it fades in after the same one-second pause that Return waits for, so it
/// never promises something Return won't do. If an older photo turns up as waiting, it goes away again.
/// Clicking it closes the welcome too, like Esc. It's only a hint: the lock, the password, the face
/// check, the tokens, the alerts and the phone check are untouched, and nothing is stored or sent.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.quietReturn.hint (the checkbox on the
/// Tap In screen, "Customise the welcome screen", under "Return closes the welcome when there are no
/// photos to check"). Needs that one switched on.
enum WelcomeQuietReturnHint {
    static let key = "tapIn.welcome.quietReturn.hint"
}

/// The faint "↩ Close" under the greeting (TapIn/WelcomeView.swift puts it there).
struct WelcomeQuietReturnHintView: View {
    /// The photos the welcome's Seen row is showing (empty when nobody was seen).
    let seen: [TapIn.Sighting]

    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @ObservedObject private var bigLook = WelcomeBigLook.shared
    @AppStorage(WelcomeQuietReturn.key) private var quietReturnOn = false
    @AppStorage(WelcomeQuietReturnHint.key) private var isOn = false
    @AppStorage(WelcomeOlderUnchecked.key) private var olderOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    /// Becomes true after the same pause Return waits for. Memory only.
    @State private var settled = false
    @State private var hovering = false

    /// The same test as WelcomeQuietReturn: nothing on the Seen row, no older photos waiting.
    private var quiet: Bool {
        guard seen.isEmpty else { return false }
        // Watching answers and history (above) keeps this up to date as photos are answered.
        if olderOn, notMeOn, WelcomeOlderUnchecked.count(tapIn.sightings, leavingOut: seen) > 0 {
            return false
        }
        return true
    }

    var body: some View {
        Group {
            if isOn, quietReturnOn, settled, tapIn.state == .home, !bigLook.isOpen, quiet {
                Button {
                    WelcomeWindow.shared.hide()
                } label: {
                    HStack(spacing: 6) {
                        WelcomeSeenMarkAllKeyCap(key: "\u{21A9}")
                        Text("Close")
                            .font(.callout.weight(.medium))
                    }
                    .opacity(hovering ? 0.9 : 0.55)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .onHover { inside in
                    withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
                }
                .help("Nothing to check this time, so Return closes the welcome, like Esc")
                .transition(.opacity)
            }
        }
        .task {
            // Return ignores the first second (the Return from your password), so the hint waits too.
            try? await Task.sleep(for: .seconds(WelcomeQuietReturn.settle))
            withAnimation(.easeOut(duration: 0.4)) { settled = true }
        }
    }
}

// MARK: - Settings

/// The checkbox under "Return closes the welcome when there are no photos to check"
/// (TapIn/WelcomeQuietReturn.swift).
struct WelcomeQuietReturnHintSettings: View {
    @AppStorage(WelcomeQuietReturnHint.key) private var isOn = false

    var body: some View {
        Toggle("Show a faint \u{201C}\u{21A9} Close\u{201D} under the greeting when Return would close it", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("When there are no photos to check, a small \u{201C}\u{21A9} Close\u{201D} key cap fades in under the greeting after a second, so it's clear what Return does. Clicking it closes the welcome too.")
    }
}

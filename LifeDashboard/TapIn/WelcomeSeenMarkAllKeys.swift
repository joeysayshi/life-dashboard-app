import SwiftUI
import AppKit

// MARK: - Shift-M / Shift-N for the welcome's Seen photos

/// Keys for this time away's "All me" / "None were me" on the welcome (daily feature, 7 Dec; the
/// top idea on the list that this task can reach). The Seen row's header already has the two
/// links (TapIn/WelcomeSeenMarkAll.swift), and the menu bar strip already answers this time away
/// with Shift-M and Shift-N (TapIn/MenuBarMarkRecentShiftKeys.swift). This brings the same keys to
/// the welcome, so a whole time away can be answered without reaching for the mouse:
///   - Shift-M answers "Me" for every photo from this time away still without an answer,
///   - Shift-N answers "Not me" for all of them,
///   - Z, while "Marked 3 photos “Me” · Undo" shows in the header, takes it back.
/// While the keys are on, the links show "⇧M" and "⇧N" key caps and the Undo line a "Z" one.
///
/// When older photos are waiting too and the "older photos to check" link has its own keys on
/// (TapIn/WelcomeMarkOlderKeys.swift), Shift-M / Shift-N go to those first, the same as in the menu
/// bar strip; once they're answered, the keys move on to this time away's. Z always takes back
/// whichever came last.
///
/// It goes through WelcomeSeenMarkAll.markAll / .undo, so it answers exactly what the links answer
/// (no answer yet, from this time away, including the "+2 more"), only while you're home, through
/// SeenPhotoAnswers, so they're only labels. The keys only count on the welcome, never while typing
/// in a box, never with ⌘, ⌥ or ⌃ held, and never while the bigger look is open (its own M and N
/// answer the open photo). Plain M, N and Z are left alone, so the evening "n" for Goodnight still
/// works. The welcome only shows after you've tapped in, so the lock, the password, the face check,
/// the tokens, the alerts and the phone check are untouched, and nothing new is stored or sent.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.seenPhotos.allKeys (the checkbox
/// on the Tap In screen, "Customise the welcome screen", under the "All me" / "None were me" one).
/// Needs those links switched on.
@MainActor
final class WelcomeSeenMarkAllKeys: ObservableObject {
    static let shared = WelcomeSeenMarkAllKeys()
    nonisolated static let key = "tapIn.welcome.seenPhotos.allKeys"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false) && WelcomeSeenMarkAll.isOn
    }

    /// Every photo from this time away the Seen row shows (not only the first six). Set by the row
    /// while it's on screen, emptied when it goes. Memory only.
    @Published var sightings: [TapIn.Sighting] = []

    private init() {}

    /// True while the older photos' own Shift-M / Shift-N would take the keys instead.
    var olderGoFirst: Bool {
        let older = WelcomeMarkOlderKeys.shared
        return WelcomeMarkOlderKeys.isOn && older.lastMarked.isEmpty && !older.waiting().isEmpty
    }

    /// Called by the welcome window's key handler (TapIn/TapInWindows.swift), after the bigger look
    /// and before the older photos' keys. That handler has already checked it's the welcome window
    /// and that you're not typing. Returns true when the key was used here.
    func handle(_ event: NSEvent) -> Bool {
        guard Self.isOn, TapIn.shared.state == .home, !sightings.isEmpty else { return false }
        // Only plain keys (Shift and Caps Lock are fine).
        let held = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.shift, .capsLock, .numericPad, .function])
        guard held.isEmpty else { return false }
        // The bigger look has its own M and N for the open photo.
        if WelcomeBigLook.shared.isOpen { return false }
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let shift = event.modifierFlags.contains(.shift)
        let model = WelcomeSeenMarkAll.shared

        switch key {
        case "m", "n":
            // Plain M and N are left alone (plain "n" is Goodnight in the evening); only Shift counts.
            guard shift else { return false }
            // Older photos with their own keys on are answered first, like the menu bar strip.
            if olderGoFirst { return false }
            // Only while the links offer it: no Undo showing and a photo waiting.
            guard model.lastMarked.isEmpty, !model.waiting(in: sightings).isEmpty else { return false }
            if !event.isARepeat {
                withAnimation(.easeOut(duration: 0.2)) {
                    model.markAll(sightings, as: key == "m" ? .me : .notMe)
                }
                WelcomeWindow.shared.stayOpen()
            }
            return true
        case "z" where !shift:
            guard let mine = model.markedAt, !model.lastMarked.isEmpty else { return false }
            // Z takes back whichever came last: this, or the older photos' Shift-M / Shift-N.
            let older = WelcomeMarkOlderKeys.shared
            if !older.lastMarked.isEmpty, let theirs = older.markedAt, theirs > mine { return false }
            if !event.isARepeat {
                withAnimation(.easeOut(duration: 0.2)) { model.undo(sightings) }
                WelcomeWindow.shared.stayOpen()
            }
            return true
        default:
            return false
        }
    }
}

// MARK: - Key caps

/// The small key cap ("⇧M", "⇧N", "Z") beside the Seen row's links, while the keys are on.
struct WelcomeSeenMarkAllKeyCap: View {
    let key: String

    var body: some View {
        Text(key)
            .font(.caption.monospaced().weight(.semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
            .foregroundStyle(.secondary)
    }
}

// MARK: - Settings

/// The checkbox under "“All me” and “None were me” over the photos" (TapIn/WelcomeSeenPhotos.swift).
struct WelcomeSeenMarkAllKeysSettings: View {
    @AppStorage(WelcomeSeenMarkAllKeys.key) private var isOn = false

    var body: some View {
        Toggle("Keys for these too: Shift-M all \u{201C}Me\u{201D}, Shift-N all \u{201C}Not me\u{201D}, Z to undo", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("On the welcome, Shift-M or Shift-N answers every photo from this time away still without an answer, and Z undoes it for 20 seconds. Older photos with their own keys on go first. Never while typing or with the bigger look open. Only labels; the lock and alerts are unchanged.")
    }
}

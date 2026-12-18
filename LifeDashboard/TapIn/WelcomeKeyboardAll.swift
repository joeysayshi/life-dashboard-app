import SwiftUI

// MARK: - One switch for every keyboard bit on the welcome

/// "Use the keyboard on the welcome" (daily feature, 7 Dec; the top idea on the list that this task
/// can reach). The welcome's keyboard shortcuts ended up spread over four one-switches, each in its
/// own corner of "Customise the welcome screen":
///   - "Use Return to close the welcome" (TapIn/WelcomeQuietReturnAll.swift): Return closes a quiet
///     welcome, the faint "↩ Close" under the greeting and "Return closes it." on the grey line.
///   - "Clear the Seen photos from the keyboard" (TapIn/WelcomeSeenKeysAll.swift): Return for "Done",
///     Return again to close, and clicking "Done" counting too.
///   - "Answer the Seen photos from the keyboard" (TapIn/WelcomeSeenAnswerKeysAll.swift): the
///     "All me" / "None were me" links over the Seen row and their Shift-M / Shift-N / Z keys.
///   - "Answer older photos from the welcome" (TapIn/WelcomeMarkOlderAll.swift): the clickable
///     "All me" / "None were me" beside "2 older photos to check" and their Shift-M / Shift-N / Z keys.
/// This one checkbox ticks (or unticks) all ten of those settings in one go.
///
/// It keeps no setting of its own: it just reads and writes those ten, so the four one-switches and
/// the separate checkboxes still work for picking and choosing. When only some are on it shows the
/// "–" (mixed) mark, and clicking it then turns them all on. It doesn't switch on the things those
/// keys work on (the Seen photos, "Me / Not me", the "older photos to check" link or "Not me"
/// labels); while any of those is off, a small grey line says which, so nothing seems broken.
///
/// It only changes which keys and links the welcome answers to: the lock, the password, the face
/// check, the tokens, the alerts and the phone check are untouched, and nothing is stored or sent
/// anywhere new. Off at first (because all ten are off at first). It sits on the Tap In screen,
/// "Customise the welcome screen", under "Under the greeting", right above "Photos of who was seen,
/// first thing".
struct WelcomeKeyboardAllSettings: View {
    // "Use Return to close the welcome" (three).
    @AppStorage(WelcomeQuietReturn.key) private var quietReturn = false
    @AppStorage(WelcomeQuietReturnHint.key) private var quietHint = false
    @AppStorage(WelcomeQuietReturnHintLine.key) private var quietHintLine = false
    // "Clear the Seen photos from the keyboard" (three).
    @AppStorage(WelcomeSeenDoneKey.key) private var seenDone = false
    @AppStorage(WelcomeSeenCloseKey.key) private var seenClose = false
    @AppStorage(WelcomeSeenClickClose.key) private var seenClickClose = false
    // "Answer the Seen photos from the keyboard" (two).
    @AppStorage(WelcomeSeenMarkAll.key) private var seenLinks = false
    @AppStorage(WelcomeSeenMarkAllKeys.key) private var seenKeys = false
    // "Answer older photos from the welcome" (two).
    @AppStorage(WelcomeMarkOlderLinks.key) private var olderLinks = false
    @AppStorage(WelcomeMarkOlderKeys.key) private var olderKeys = false

    // What those keys work on, only read here to say what's still missing.
    @AppStorage(WelcomeSeenPhotos.key) private var seenPhotosOn = false
    @AppStorage(SeenPhotoAnswers.key) private var askOn = false
    @AppStorage(WelcomeOlderUnchecked.key) private var olderLinkOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    private var anyOn: Bool {
        [quietReturn, quietHint, quietHintLine, seenDone, seenClose, seenClickClose,
         seenLinks, seenKeys, olderLinks, olderKeys].contains(true)
    }

    /// The switches the Seen and older-photo keys need that are still off, in plain words.
    private var missing: [String] {
        var list: [String] = []
        if !seenPhotosOn { list.append("\u{201C}Photos of who was seen, first thing\u{201D}") }
        if !askOn { list.append("\u{201C}Me / Not me\u{201D} under each photo") }
        if !olderLinkOn { list.append("the \u{201C}2 older photos to check\u{201D} link") }
        if !notMeOn { list.append("\u{201C}Not me\u{201D} labels in Visitor history") }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Toggle(sources:) shows ticked when all are on, "–" when some are, and sets them all together.
            Toggle(sources: [$quietReturn, $quietHint, $quietHintLine,
                             $seenDone, $seenClose, $seenClickClose,
                             $seenLinks, $seenKeys,
                             $olderLinks, $olderKeys], isOn: \.self) {
                Label("Use the keyboard on the welcome (every key setting below at once)", systemImage: "keyboard")
            }
            .toggleStyle(.checkbox)
            .help("Ticks all four one-switches together: Use Return to close the welcome, Clear the Seen photos from the keyboard, Answer the Seen photos from the keyboard and Answer older photos from the welcome. Untick it to turn them all off. The separate checkboxes still work on their own. Only keys and labels; the lock and alerts are unchanged.")
            if anyOn, !missing.isEmpty {
                Text("The photo keys also need \(missing.joined(separator: ", ")) switched on.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 28)
            }
        }
    }
}

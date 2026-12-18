import SwiftUI

// MARK: - "3 photos to check" on the Tap In screen

/// "Not checked" count on the Tap In screen (daily feature, 2 Dec; the top idea on the list).
/// When some of the camera's photos haven't been answered yet ("Me" or "Not me"), the
/// "Seen while you were away" panel shows a small orange "3 photos to check" link next to
/// Visitor history. Clicking it opens Visitor history straight on the "Not checked" filter, so
/// they can be gone through one after another. Once every photo is answered the link goes away.
///
/// It counts the same photos as the "Not checked" filter (SeenPhotoAnswers says .unanswered),
/// so it needs the "Not me" labels in Visitor history to be on (TapIn/VisitorNotMe.swift).
/// Read only: it never changes the face check, the alerts, the lock, the tokens or the phone
/// check, and nothing is sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.history.uncheckedCount (the checkbox in
/// Visitor history's header, next to "Not me" labels).
enum VisitorUnchecked {
    static let key = "tapIn.history.uncheckedCount"

    /// How many photos have no answer yet.
    @MainActor
    static func count(_ sightings: [TapIn.Sighting]) -> Int {
        let answers = SeenPhotoAnswers.shared
        return sightings.reduce(0) { $0 + (answers.answer(for: $1) == .unanswered ? 1 : 0) }
    }

    /// "1 photo to check" or "3 photos to check".
    static func title(_ count: Int) -> String {
        count == 1 ? "1 photo to check" : "\(count) photos to check"
    }
}

/// The small link in the "Seen while you were away" panel's header. Shows nothing when it's
/// switched off, when the "Not me" labels are off, or when every photo is answered.
struct VisitorUncheckedLink: View {
    let sightings: [TapIn.Sighting]
    let open: () -> Void
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @AppStorage(VisitorUnchecked.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        // Reading answers and history here keeps the count up to date as photos are answered.
        let count = isOn && notMeOn ? VisitorUnchecked.count(sightings) : 0
        if count > 0 {
            Button(action: open) {
                Label(VisitorUnchecked.title(count), systemImage: "questionmark.circle.fill")
                    .foregroundStyle(Theme.ember)
            }
            .buttonStyle(.link)
            .help("Opens Visitor history on the \u{201C}Not checked\u{201D} filter, so you can say \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} for each one.")
        }
    }
}

/// The checkbox in Visitor history's header, shown while "Not me" labels are on.
struct VisitorUncheckedSettings: View {
    @AppStorage(VisitorUnchecked.key) private var isOn = false

    var body: some View {
        Toggle("Count on the Tap In screen", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("Shows \u{201C}3 photos to check\u{201D} on the Tap In screen's \u{201C}Seen while you were away\u{201D} panel while some photos aren't answered yet. Clicking it opens this list on \u{201C}Not checked\u{201D}.")
    }
}

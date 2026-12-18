import SwiftUI

// MARK: - "Not me" in Visitor history

/// "Not me" in Visitor history (daily feature, 2 Dec; the top idea on the list). The welcome
/// screen's "Me / Not me" answers (TapIn/SeenPhotoAnswers.swift) now show up in Visitor history
/// too, and can be given there:
///
/// - Photos you said weren't you get the same orange "Not me" badge as on the welcome screen.
/// - The filter becomes Everyone / Not checked / Not me / Me, so "Not me" shows only the photos
///   you said weren't you, and "Not checked" the ones still to answer.
/// - The bigger view has "Not me" beside "It was me", and right-clicking a photo offers both.
/// - Each day and the title count how many weren't you.
///
/// Both answers are the same labels the welcome uses (tapIn.itWasMe and tapIn.notMe), so
/// answering in one place shows in the other. They're only labels: they never change the face
/// check, the alerts, the lock, the tokens or the phone check, and nothing is sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.history.notMe (the checkbox in Visitor
/// history's header, next to the filter).
enum VisitorNotMe {
    static let key = "tapIn.history.notMe"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
}

/// The orange "Not me" badge on a photo, the same as the welcome screen's.
struct VisitorNotMeBadge: View {
    var padding: CGFloat = 6

    var body: some View {
        Label("Not me", systemImage: "person.fill.questionmark")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.ember)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.regularMaterial, in: Capsule())
            .padding(padding)
    }
}

/// The checkbox in Visitor history's header.
struct VisitorNotMeSettings: View {
    @AppStorage(VisitorNotMe.key) private var isOn = false

    var body: some View {
        Toggle("\u{201C}Not me\u{201D} labels", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("Shows the \u{201C}Not me\u{201D} answers from the welcome screen here, lets you give them here too, and makes the \u{201C}Not me\u{201D} filter show only photos you said weren't you. Only labels: the lock and alerts are unchanged.")
    }
}

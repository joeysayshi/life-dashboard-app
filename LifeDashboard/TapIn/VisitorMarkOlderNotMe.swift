import SwiftUI

// MARK: - "None were me" in Visitor history

/// "None were me" in Visitor history (daily feature, 6 Dec, nineteenth; the top idea on the list that
/// this task can reach). The partner of "Mark the older ones as Me" (TapIn/VisitorMarkOlder.swift),
/// the way the menu bar strip has "None were me" beside "All older ones were me"
/// (TapIn/MenuBarMarkOlderNotMeLink.swift). When the card at the top of Visitor history says
/// "5 older photos still to check", a second button, "None were me", now sits beside the green one.
/// One click answers "Not me" for every photo from before you last left that still has no answer, for
/// clearing a backlog of real visitors (a cleaner, a friend, a delivery) in one go. The card then says
/// "Marked 5 older photos “Not me”" with the same Undo for two minutes, which takes the "Not me" off
/// again (back to "Not checked") for every one still marked "Not me".
///
/// It goes through VisitorMarkOlder.markAll(as: .notMe), so the same rules hold: only while home, only
/// photos from before you last left with no answer (this time away's and ones already answered are
/// left alone), and Undo is forgotten when Visitor history closes. It's all just labels: a "Not me"
/// label doesn't send or start anything, and the photos stay in Visitor history under "Not me". The
/// lock, the password, the face check, the tokens, the alerts and the phone check are untouched, and
/// nothing new is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.visitor.markOlderNotMe (the checkbox at the
/// bottom of Visitor history's list, under "Mark the older ones as Me"'s, shown once that one is on).
@MainActor
enum VisitorMarkOlderNotMe {
    nonisolated static let key = "tapIn.visitor.markOlderNotMe"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false) && VisitorMarkOlder.isOn
    }
}

/// The ember button, placed before the green one on the card. Shows nothing when it's off. `count`
/// is how many older photos are waiting.
struct VisitorMarkOlderNotMeButton: View {
    let count: Int
    @AppStorage(VisitorMarkOlderNotMe.key) private var isOn = false

    var body: some View {
        if isOn && count > 0 {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { VisitorMarkOlder.shared.markAll(as: .notMe) }
            } label: {
                Label(count == 1 ? "It wasn\u{2019}t me" : "None were me",
                      systemImage: "person.fill.xmark")
            }
            .buttonStyle(.bordered)
            .tint(Theme.ember)
            .help("Answers \u{201C}Not me\u{201D} for \(count == 1 ? "the 1 photo" : "all \(count) photos") from before you last left with no answer yet, for a backlog of real visitors. Photos from this time away and ones already answered are left alone. Undo for two minutes.")
            .transition(.opacity)
        }
    }
}

// MARK: - Settings

/// The checkbox under "Mark the older ones as Me"'s at the bottom of Visitor history's list. Shown
/// once that one is on, since the button sits on its card.
struct VisitorMarkOlderNotMeSettings: View {
    @AppStorage(VisitorMarkOlderNotMe.key) private var isOn = false
    @AppStorage(VisitorMarkOlder.key) private var markOlderOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        if notMeOn && markOlderOn {
            Toggle("\u{201C}None were me\u{201D} button beside it (all older ones were not me), for a backlog of real visitors", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("An ember button on the same card that answers \u{201C}Not me\u{201D} for every photo from before you last left with no answer yet, with Undo for two minutes. Only labels; the lock and alerts are unchanged.")
        }
    }
}

import SwiftUI

// MARK: - Clickable "All me" / "None were me" on the welcome's "older photos to check" link

/// Clickable "All me" and "None were me" beside the welcome's "2 older photos to check" link (daily
/// feature, 6 Dec, twenty-second; the top idea on the list that this task can reach). Shift-M and
/// Shift-N already answer every photo that link counts (TapIn/WelcomeMarkOlderKeys.swift); this puts
/// the same two answers on the screen for the mouse, like the menu bar strip's "All older ones were
/// me · None were me" links (TapIn/MenuBarMarkOlder.swift, TapIn/MenuBarMarkOlderNotMeLink.swift):
///   - green "All me" answers "Me" for every photo the link counts,
///   - ember "None were me" answers "Not me" for all of them, for a backlog of real visitors.
/// With one photo waiting they read "It was me" and "It wasn't me". Afterwards the link turns into
/// the same "Marked 5 older photos “Me” · Undo" line the keys use, for 20 seconds; clicking Undo
/// takes it back for any photo still marked that way.
///
/// It goes through WelcomeMarkOlderKeys.markAll, so it answers exactly what the keys answer (no
/// answer yet, not in the welcome's Seen row), only while you're home, through SeenPhotoAnswers, so
/// they're only labels. Each click keeps the welcome up for another two minutes. The welcome only
/// shows after you've tapped in, so the lock, the password, the face check, the tokens, the alerts
/// and the phone check are untouched, and nothing new is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.olderUnchecked.links (the checkbox
/// on the Tap In screen, "Customise the welcome screen", under the link's keys checkbox). Needs the
/// "2 older photos to check" link and the "Not me" labels switched on; it doesn't need the keys.
enum WelcomeMarkOlderLinks {
    static let key = "tapIn.welcome.olderUnchecked.links"

    static var isOn: Bool {
        let defaults = UserDefaults.standard
        return (defaults.object(forKey: key) as? Bool ?? false)
            && (defaults.object(forKey: WelcomeOlderUnchecked.key) as? Bool ?? false)
            && VisitorNotMe.isOn
    }
}

/// "All me · None were me" beside the "2 older photos to check" link. Shows nothing when it's off.
/// `count` is how many photos the link counts (it only shows the link when that's above 0).
struct WelcomeMarkOlderLinksRow: View {
    let count: Int
    @AppStorage(WelcomeMarkOlderLinks.key) private var isOn = false

    var body: some View {
        if isOn && count > 0 {
            HStack(spacing: 8) {
                Button {
                    mark(.me)
                } label: {
                    Label(count == 1 ? "It was me" : "All me", systemImage: "person.fill.checkmark")
                }
                .buttonStyle(.link)
                .foregroundStyle(Theme.good)
                .help("Answers \u{201C}Me\u{201D} for \(photos) this link counts, without opening Visitor history. Undo for 20 seconds.")

                Text("\u{00B7}")
                    .foregroundStyle(.tertiary)

                Button {
                    mark(.notMe)
                } label: {
                    Label(count == 1 ? "It wasn\u{2019}t me" : "None were me", systemImage: "person.fill.xmark")
                }
                .buttonStyle(.link)
                .foregroundStyle(Theme.ember)
                .help("Answers \u{201C}Not me\u{201D} for \(photos) this link counts, for a backlog of real visitors. Undo for 20 seconds.")
            }
            .font(.callout.weight(.medium))
            .lineLimit(1)
            .fixedSize()
            .transition(.opacity)
        }
    }

    private var photos: String {
        count == 1 ? "the 1 photo" : "all \(count) photos"
    }

    @MainActor
    private func mark(_ answer: SeenPhotoAnswers.Answer) {
        withAnimation(.easeOut(duration: 0.2)) {
            _ = WelcomeMarkOlderKeys.shared.markAll(as: answer, fromLinks: true)
        }
        WelcomeWindow.shared.stayOpen()
    }
}

// MARK: - Settings

/// The checkbox under the link's keys checkbox (TapIn/WelcomeOlderUnchecked.swift).
struct WelcomeMarkOlderLinksSettings: View {
    @AppStorage(WelcomeMarkOlderLinks.key) private var isOn = false

    var body: some View {
        Toggle("Clickable \u{201C}All me\u{201D} and \u{201C}None were me\u{201D} beside it, to answer them all in one go", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("Two small links beside \u{201C}2 older photos to check\u{201D} on the welcome: green \u{201C}All me\u{201D} answers \u{201C}Me\u{201D} for every photo it counts, ember \u{201C}None were me\u{201D} answers \u{201C}Not me\u{201D}, with Undo for 20 seconds. Only labels; the lock and alerts are unchanged.")
    }
}

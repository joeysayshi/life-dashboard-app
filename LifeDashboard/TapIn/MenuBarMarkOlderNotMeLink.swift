import SwiftUI

// MARK: - "All older ones were not me" as a link in the menu bar strip

/// "All older ones were not me" for the mouse (daily feature, 6 Dec, eighteenth; the top idea on the
/// list that this task can reach). The partner of the green "All older ones were me" link
/// (TapIn/MenuBarMarkOlder.swift) and of Shift-N (TapIn/MenuBarMarkOlderNotMeKey.swift): when the
/// menu bar strip of waiting photos says "Older: 5", a small ember "None were me" link (short, so both
/// fit on one line of the panel) now sits beside the green one, separated by a dot. One click answers "Not me" for every photo from
/// before you last left that still has no answer, for clearing a backlog of real visitors (a cleaner,
/// a friend, a delivery) without the keyboard. The line then reads "Marked 5 older photos “Not me” ·
/// Undo" for 20 seconds, exactly as after Shift-N, and Undo (or Z with the keys on) takes the "Not me"
/// off again for every one still marked "Not me".
///
/// It goes through MenuBarMarkOlder.markAll(as: .notMe), so the same rules hold: only while home, only
/// photos from before you last left with no answer (this time away's and ones already answered are
/// left alone), and it's all just labels. A "Not me" label doesn't send or start anything; the photos
/// stay in Visitor history under "Not me" as they would after pressing N. The lock, the password, the
/// face check, the tokens, the alerts and the phone check are untouched, and nothing new is stored or
/// sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.markOlderNotMeLink (Settings,
/// General, "Menu bar panel", under the Shift-N checkbox; shown once the "All older ones were me" link
/// is on, since it sits beside it).
@MainActor
enum MenuBarMarkOlderNotMeLink {
    nonisolated static let key = "tapIn.menuBar.markOlderNotMeLink"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false) && MenuBarMarkOlder.isOn
    }
}

/// The ember link itself, placed after the green one by MenuBarMarkOlderLine. Shows nothing when it's
/// off. `older` is how many older photos are waiting (the line only shows it when that's above 0).
struct MenuBarMarkOlderNotMeLinkButton: View {
    let older: Int
    @AppStorage(MenuBarMarkOlderNotMeLink.key) private var isOn = false

    var body: some View {
        if isOn && older > 0 {
            Text("\u{00B7}")
                .foregroundStyle(.tertiary)
            Button {
                MenuBarMarkOlder.shared.markAll(as: .notMe)
            } label: {
                Label(older == 1 ? "It wasn\u{2019}t me" : "None were me",
                      systemImage: "person.fill.xmark")
            }
            .buttonStyle(.link)
            .foregroundStyle(Theme.ember)
            .help("Answers \u{201C}Not me\u{201D} for \(older == 1 ? "the 1 photo" : "all \(older) photos") from before you last left with no answer yet, for a backlog of real visitors. This time away\u{2019}s photos and ones already answered are left alone. Undo for 20 seconds.")
            .transition(.opacity)
        }
    }
}

// MARK: - Settings

/// The checkbox under Shift-N's (Settings, General, "Menu bar panel"). Shown once the "All older ones
/// were me" link is on; it doesn't need the keys.
struct MenuBarMarkOlderNotMeLinkSettings: View {
    @AppStorage(MenuBarMarkOlderNotMeLink.key) private var isOn = false
    @AppStorage(MenuBarMarkOlder.key) private var linkOn = false
    @AppStorage(MenuBarAnswerBacklog.key) private var backlogOn = false
    @AppStorage(MenuBarAnswerPeek.key) private var peekOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn && stripOn && peekOn && backlogOn && linkOn {
            Toggle("\u{201C}None were me\u{201D} link beside it (all older ones were not me), for a backlog of real visitors", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("An ember link beside \u{201C}All older ones were me\u{201D} that answers \u{201C}Not me\u{201D} for every photo from before you last left with no answer yet, with Undo for 20 seconds. Only labels; the lock and alerts are unchanged.")
        }
    }
}

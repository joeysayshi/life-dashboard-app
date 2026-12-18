import SwiftUI

// MARK: - "2 older photos to check" on the welcome screen

/// "Photos to check" on the welcome screen (daily feature, 3 Dec; the top idea on the list).
/// When you tap in and some of the camera's older photos still have no "Me" or "Not me" answer
/// (not just the ones from this time away), a small orange "2 older photos to check" link sits
/// under the "Seen while you were out" row. One click closes the welcome and opens the Tap In
/// screen with Visitor history already on the "Not checked" filter, the same way the menu bar
/// panel's line does (TapIn/MenuBarUnchecked.swift).
///
/// - Photos already showing in the welcome's Seen row aren't counted, since they can be answered
///   right there. When that row isn't showing, the link just reads "2 photos to check".
/// - The count drops as photos are answered, and the link goes away when none are left.
///
/// It counts the same photos as the "Not checked" filter (SeenPhotoAnswers says .unanswered),
/// so it needs the "Not me" labels in Visitor history to be on (TapIn/VisitorNotMe.swift).
/// It only appears after you've tapped in, so the lock, the password, the face check, the
/// tokens, the alerts and the phone check are untouched. Read only, nothing is sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.olderUnchecked (on the Tap In
/// screen, "Customise the welcome screen", under "Photos of who was seen, first thing").
enum WelcomeOlderUnchecked {
    static let key = "tapIn.welcome.olderUnchecked"

    /// How many photos have no answer yet, leaving out the ones the welcome already shows.
    @MainActor
    static func count(_ sightings: [TapIn.Sighting], leavingOut shown: [TapIn.Sighting]) -> Int {
        let onScreen = Set(shown.map(\.url))
        return VisitorUnchecked.count(sightings.filter { !onScreen.contains($0.url) })
    }

    /// "1 older photo to check", or "3 photos to check" when there's no Seen row above it.
    static func title(_ count: Int, older: Bool) -> String {
        guard older else { return VisitorUnchecked.title(count) }
        return count == 1 ? "1 older photo to check" : "\(count) older photos to check"
    }
}

/// The small link under the welcome's Seen row (or under the greeting when there's no Seen row).
/// Shows nothing when it's switched off, when the "Not me" labels are off, or when every older
/// photo is answered.
struct WelcomeOlderUncheckedLink: View {
    /// The photos the welcome's Seen row is showing right now (may be empty).
    let shown: [TapIn.Sighting]
    let close: () -> Void
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @ObservedObject private var keys = WelcomeMarkOlderKeys.shared
    @AppStorage(WelcomeOlderUnchecked.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @State private var hovering = false

    var body: some View {
        // Reading answers and history here keeps the count up to date as photos are answered.
        let count = isOn && notMeOn ? WelcomeOlderUnchecked.count(tapIn.sightings, leavingOut: shown) : 0
        if isOn && notMeOn && !keys.lastMarked.isEmpty {
            // Just answered with Shift-M or Shift-N: "Marked 5 older photos “Me” · Z Undo" in the
            // link's place for 20 seconds (TapIn/WelcomeMarkOlderKeys.swift).
            WelcomeMarkOlderUndoLine()
        } else if count > 0 {
            HStack(spacing: 12) {
                Button(action: open) {
                    HStack(spacing: 6) {
                        Image(systemName: "questionmark.circle.fill")
                        Text(WelcomeOlderUnchecked.title(count, older: !shown.isEmpty))
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .opacity(hovering ? 1 : 0.6)
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.ember)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.ember.opacity(hovering ? 0.18 : 0.12), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
                }
                .help("Closes the welcome and opens Visitor history on the \u{201C}Not checked\u{201D} filter, so you can say \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} for each one.")
                // "Space · Look here": the same photos large, right on the welcome (TapIn/WelcomeOlderBigLook.swift).
                WelcomeOlderBigLookButton()
                // "⇧M All me · ⇧N None were me" when the keys are on (TapIn/WelcomeMarkOlderKeys.swift).
                WelcomeMarkOlderKeysHint()
                // Clickable "All me · None were me" when that's on (TapIn/WelcomeMarkOlderLinks.swift).
                WelcomeMarkOlderLinksRow(count: count)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
        }
    }

    /// Same route as the menu bar panel's line: a flag the Tap In screen picks up.
    private func open() {
        MenuBarUnchecked.shared.openRequested = true
        Router.shared.pane = .tapIn
        close()
        TapIn.openMainWindow()
    }
}

/// The switch on the Tap In screen, "Customise the welcome screen", under the Seen photos one.
struct WelcomeOlderUncheckedSettings: View {
    @AppStorage(WelcomeOlderUnchecked.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $isOn) {
                Label("\u{201C}2 older photos to check\u{201D} link", systemImage: "questionmark.circle")
            }
            .help("When you tap in and older photos still have no \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} answer, the welcome shows a small link that opens Visitor history on \u{201C}Not checked\u{201D}.")
            if isOn, !notMeOn {
                Text("Needs \u{201C}Not me\u{201D} labels, in Visitor history on the Tap In screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 28)
            }
            // Space for a bigger look at these too (TapIn/WelcomeOlderBigLook.swift).
            if isOn {
                WelcomeOlderBigLookSettings()
                    .padding(.leading, 28)
                // One switch for both answer settings below (TapIn/WelcomeMarkOlderAll.swift).
                WelcomeMarkOlderAllSettings()
                    .padding(.leading, 28)
                // Shift-M / Shift-N / Z for these (TapIn/WelcomeMarkOlderKeys.swift).
                WelcomeMarkOlderKeysSettings()
                    .padding(.leading, 28)
                // Clickable "All me" / "None were me" for the mouse (TapIn/WelcomeMarkOlderLinks.swift).
                WelcomeMarkOlderLinksSettings()
                    .padding(.leading, 28)
            }
        }
    }
}

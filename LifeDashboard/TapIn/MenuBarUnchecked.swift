import SwiftUI

// MARK: - "Photos to check" in the menu bar panel

/// "Photos to check" in the menu bar panel (daily feature, 2 Dec; the top idea on the list).
/// After you tap in, while some of the camera's photos still have no "Me" or "Not me" answer,
/// the menu bar panel's Tap In row shows a small orange "3 photos to check" line. One click
/// opens Life Dashboard on the Tap In screen with Visitor history already showing the
/// "Not checked" filter, the same as the "3 photos to check" link on the Tap In screen
/// (TapIn/VisitorUnchecked.swift). The line goes away once every photo is answered.
///
/// It counts the same photos as the "Not checked" filter (SeenPhotoAnswers says .unanswered),
/// so it needs the "Not me" labels in Visitor history to be on (TapIn/VisitorNotMe.swift).
/// It only shows while you're home, never on the lock side. Read only: it never changes the
/// face check, the alerts, the lock, the tokens or the phone check, and nothing is sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.uncheckedCount (in Visitor
/// history's header next to "Count on the Tap In screen", and Settings, General, "Menu bar panel").
@MainActor
final class MenuBarUnchecked: ObservableObject {
    static let shared = MenuBarUnchecked()

    nonisolated static let key = "tapIn.menuBar.uncheckedCount"

    /// Set when the line is clicked; the Tap In screen picks it up, opens Visitor history on
    /// "Not checked" and clears it.
    @Published var openRequested = false

    private init() {}

    /// Called by the Tap In screen: true once, if the menu bar asked for Visitor history.
    func takeRequest() -> Bool {
        guard openRequested else { return false }
        openRequested = false
        return true
    }
}

/// The small line under the menu bar panel's Tap In row. Shows nothing when it's switched off,
/// when the "Not me" labels are off, while Away, or when every photo is answered.
struct MenuBarUncheckedLine: View {
    let openScreen: () -> Void
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @AppStorage(MenuBarUnchecked.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    // "Me" and "Not me" right in the panel (TapIn/MenuBarAnswerStrip.swift), off at first.
    @ObservedObject private var strip = MenuBarAnswerStrip.shared
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false

    var body: some View {
        // Reading answers and history here keeps the count up to date as photos are answered.
        let count = isOn && notMeOn && tapIn.state == .home ? VisitorUnchecked.count(tapIn.sightings) : 0
        if count > 0 {
            Button {
                if stripOn {
                    // Folds the strip of waiting photos open or shut, without opening the main window.
                    strip.toggle()
                } else {
                    MenuBarUnchecked.shared.openRequested = true
                    openScreen()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "questionmark.circle.fill")
                    Text(VisitorUnchecked.title(count))
                    Spacer(minLength: 4)
                    Image(systemName: stripOn ? (strip.expanded ? "chevron.up" : "chevron.down") : "chevron.right")
                        .font(.caption2.weight(.semibold))
                }
                .font(.callout)
                .foregroundStyle(Theme.ember)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Theme.ember.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(stripOn
                  ? "Shows the waiting photos here, with \u{201C}Me\u{201D} and \u{201C}Not me\u{201D} under each. Click again to fold them away."
                  : "Opens Visitor history on the \u{201C}Not checked\u{201D} filter, so you can say \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} for each one.")
        }
    }
}

/// The switch, in Visitor history's header (as a checkbox) and in Settings, General, "Menu bar panel".
struct MenuBarUncheckedSettings: View {
    /// Settings shows a short note when the "Not me" labels it needs are off.
    var showNeeds = false
    @AppStorage(MenuBarUnchecked.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(showNeeds ? "\u{201C}Photos to check\u{201D} on the Tap In row" : "Count in the menu bar", isOn: $isOn)
                .help("After you tap in, the menu bar panel's Tap In row shows \u{201C}3 photos to check\u{201D} while some photos aren't answered yet. One click opens Visitor history on \u{201C}Not checked\u{201D}.")
            if showNeeds, isOn, !notMeOn {
                Text("Needs \u{201C}Not me\u{201D} labels, in Visitor history on the Tap In screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
            }
        }
    }
}

import SwiftUI

// MARK: - "Photos to check" when the desktop buddy is clicked while Hey Joey is off

/// "Photos to check" when the buddy is clicked while Hey Joey is off (daily feature, 5 Dec, twelfth;
/// the next idea on the list). Clicking Joey's desktop buddy (Views/Joey/JoeyBuddy.swift) normally
/// means "Hey Joey". With Hey Joey switched off it only said "Hey Joey is off". Now, when some of the
/// camera's photos still have no "Me" or "Not me" answer, the bubble also offers them:
/// "Hey Joey is off · 3 photos to check. Click me again to see them." A second click in the next
/// few seconds opens the Tap In screen with Visitor history on the "Not checked" filter, the same
/// route as the buddy's badge and the menu bar panel's line. After that, a click is back to normal.
///
/// It counts the same photos as the "Not checked" filter (VisitorUnchecked.count), so it needs the
/// "Not me" labels (TapIn/VisitorNotMe.swift). Only while you're home: the buddy already hides while
/// Away, and opening does nothing while Away, so it never brings a window up over the lock. Read only
/// as far as Tap In goes: the lock, the password, the face check, the tokens, the alerts and the
/// phone check are untouched. Nothing is stored or sent anywhere new; the offer is kept in memory.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.buddy.offPhotos (off).
@MainActor
enum BuddyOffPhotos {
    nonisolated static let key = "tapIn.buddy.offPhotos"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// How long the "click me again" offer stays open after the bubble shows it.
    static let offerFor: TimeInterval = 8

    /// When the current offer runs out. In memory only.
    private static var offerUntil = Date.distantPast

    /// What a click on the buddy while Hey Joey is off should do.
    enum Answer {
        /// Show this line in the bubble (the offer).
        case offer(String)
        /// The photos were opened.
        case opened
    }

    /// How many photos still want a look. 0 when the switch is off, the "Not me" labels are off,
    /// or you're not home.
    static var count: Int {
        guard isOn, VisitorNotMe.isOn, TapIn.shared.state == .home else { return 0 }
        return VisitorUnchecked.count(TapIn.shared.sightings)
    }

    /// The buddy was clicked while Hey Joey is off. nil means nothing to offer: it says
    /// "Hey Joey is off" as before.
    static func clicked() -> Answer? {
        let now = count
        guard now > 0 else {
            offerUntil = .distantPast
            return nil
        }
        if Date() < offerUntil {
            // The second click: Visitor history on "Not checked".
            offerUntil = .distantPast
            open()
            return .opened
        }
        offerUntil = Date().addingTimeInterval(offerFor)
        return .offer("Hey Joey is off \u{00B7} \(VisitorUnchecked.title(now)). Click me again to see them.")
    }

    /// Visitor history on "Not checked", the same route as the badge and the menu bar panel's line.
    private static func open() {
        // While Away it does nothing at all: never a window over the lock.
        guard TapIn.shared.state == .home else { return }
        MenuBarUnchecked.shared.openRequested = true
        Router.shared.pane = .tapIn
        TapIn.openMainWindow()
    }
}

// MARK: - Settings

/// The switch, in Settings, Joey, Voice (under the buddy's other "photos to check" switches) and on
/// the Tap In screen's Status panel, under the same ones.
struct BuddyOffPhotosSettings: View {
    @AppStorage(BuddyOffPhotos.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @AppStorage(JoeyBuddy.key) private var buddyOn = true
    @ObservedObject private var heyJoey = HeyJoey.shared
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("While Hey Joey is off, clicking the desktop buddy offers the photos to check", isOn: $isOn)
                .toggleStyle(.switch)
                .help("With Hey Joey switched off, clicking the desktop buddy says \u{201C}Hey Joey is off\u{201D}. With this on, when photos from the camera are still waiting for \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}, it also says how many, and a second click opens Visitor history on Not checked.")
            if isOn {
                VStack(alignment: .leading, spacing: 6) {
                    // Reading answers here keeps the count up to date as photos are answered.
                    let count = notMeOn && tapIn.state == .home ? VisitorUnchecked.count(tapIn.sightings) : 0
                    Label(count > 0 ? "Next click while Hey Joey is off \u{00B7} \(VisitorUnchecked.title(count))" : "Nothing to check right now",
                          systemImage: count > 0 ? "hand.tap.fill" : "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(count > 0 ? Theme.ember : .secondary)
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 20)
            }
        }
    }

    private var note: String {
        var parts = ["Click once for the count, again within 8 seconds to open Visitor history on Not checked. Never while Away."]
        if heyJoey.isOn {
            parts.append("Hey Joey is on right now, so a click still means \u{201C}Hey Joey\u{201D}; this only matters while it's off.")
        }
        if !buddyOn {
            parts.append("The desktop buddy is hidden: switch it on in Settings, Joey, Voice.")
        }
        if !notMeOn {
            parts.append("Needs \u{201C}Not me\u{201D} labels: turn them on in Visitor history's header, under \u{201C}Seen while you were away\u{201D}.")
        }
        return parts.joined(separator: " ")
    }
}

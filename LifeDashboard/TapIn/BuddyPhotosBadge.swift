import SwiftUI
import AppKit

// MARK: - "Photos to check" on the desktop buddy

/// "Photos to check" on the desktop buddy (daily feature, 5 Dec, tenth; the next idea on the list).
/// When Joey's little desktop buddy (Views/Joey/JoeyBuddy.swift) is showing and some of the camera's
/// photos still have no "Me" or "Not me" answer, a tiny orange badge with the number sits on the
/// buddy's head (top right, it hops and squishes with him). Click the badge and Life Dashboard opens
/// the Tap In screen with Visitor history already on the "Not checked" filter, the same route as the
/// menu bar panel's "photos to check" line. A click anywhere else on the buddy still means "Hey Joey".
/// The buddy's right-click menu gets a "3 photos to check" item too.
///
/// It counts the same photos as the "Not checked" filter (VisitorUnchecked.count), so it needs the
/// "Not me" labels in Visitor history (TapIn/VisitorNotMe.swift). Only while you're home: the buddy
/// already hides while Away, and a click while Away does nothing. Read only as far as Tap In goes:
/// the lock, the password, the face check, the tokens, the alerts and the phone check are untouched.
/// Nothing is stored or sent anywhere new.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.buddy.photosBadge (off).
@MainActor
enum BuddyPhotosBadge {
    nonisolated static let key = "tapIn.buddy.photosBadge"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// The badge's size, and where its centre sits from the centre of the buddy's body
    /// (right and up, in points). JoeyBuddy's panel uses these to tell a click on the badge.
    nonisolated static let size: CGFloat = 20
    static var offset: CGSize { CGSize(width: JoeyBuddy.bodySize * 0.37, height: JoeyBuddy.bodySize * 0.37) }

    /// How many photos still want a look: the badge's number. 0 (no badge) when the switch is off,
    /// the "Not me" labels are off, or you're not home.
    static var count: Int {
        guard isOn, VisitorNotMe.isOn, TapIn.shared.state == .home else { return 0 }
        return VisitorUnchecked.count(TapIn.shared.sightings)
    }

    /// The badge (or its menu item) was clicked: Visitor history on "Not checked".
    static func open() {
        // While Away it does nothing at all: never a window over the lock.
        guard TapIn.shared.state == .home, count > 0 else { return }
        // The same route as the menu bar panel's line and the Hey Joey banner's chip: a flag the
        // Tap In screen picks up, then the Tap In screen in the main window.
        MenuBarUnchecked.shared.openRequested = true
        Router.shared.pane = .tapIn
        TapIn.openMainWindow()
    }
}

// MARK: - The badge on the buddy's head

/// The badge itself: a small orange circle with the number, ringed in white so it reads on the
/// buddy's glow and on any wallpaper. It watches the photos and answers itself, so it comes and
/// goes as photos are answered even while the buddy isn't drawing frames.
struct BuddyPhotosBadgeView: View {
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var history = VisitorHistory.shared
    @AppStorage(BuddyPhotosBadge.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        // Reading answers and history here keeps the count up to date as photos are answered.
        let count = isOn && notMeOn && tapIn.state == .home ? VisitorUnchecked.count(tapIn.sightings) : 0
        ZStack {
            if count > 0 {
                Text(count > 9 ? "9+" : "\(count)")
                    .font(.system(size: count > 9 ? 9 : 11, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: BuddyPhotosBadge.size, height: BuddyPhotosBadge.size)
                    .background(Circle().fill(Theme.ember))
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                    .accessibilityLabel(VisitorUnchecked.title(count))
            }
        }
        .frame(width: BuddyPhotosBadge.size, height: BuddyPhotosBadge.size)
        .animation(.spring(response: 0.35, dampingFraction: 0.55), value: count)
    }
}

// MARK: - Settings

/// The switch, in Settings, Joey, Voice (under the desktop buddy's switches) and on the Tap In
/// screen's Status panel, under "“Photos to check” in full-screen Joey".
struct BuddyPhotosBadgeSettings: View {
    @AppStorage(BuddyPhotosBadge.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @AppStorage(JoeyBuddy.key) private var buddyOn = true
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("\u{201C}Photos to check\u{201D} badge on the desktop buddy", isOn: $isOn)
                .toggleStyle(.switch)
                .help("While photos from the camera are still waiting for \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}, a small orange number sits on the desktop buddy's head. Click it for Visitor history on \u{201C}Not checked\u{201D}.")
            if isOn {
                VStack(alignment: .leading, spacing: 6) {
                    // Reading answers here keeps the count up to date as photos are answered.
                    let count = notMeOn && tapIn.state == .home ? VisitorUnchecked.count(tapIn.sightings) : 0
                    Label(count > 0 ? "Badge showing \u{00B7} \(VisitorUnchecked.title(count))" : "Nothing to check right now",
                          systemImage: count > 0 ? "questionmark.circle.fill" : "checkmark.circle")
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
        var parts = ["Click the badge to check them; a click anywhere else on the buddy is still \u{201C}Hey Joey\u{201D}. Right-click the buddy for the same. It goes once every photo is answered, and never shows while Away."]
        if !buddyOn {
            parts.append("The desktop buddy is hidden: switch it on in Settings, Joey, Voice.")
        }
        if !notMeOn {
            parts.append("Needs \u{201C}Not me\u{201D} labels: turn them on in Visitor history's header, under \u{201C}Seen while you were away\u{201D}.")
        }
        return parts.joined(separator: " ")
    }
}

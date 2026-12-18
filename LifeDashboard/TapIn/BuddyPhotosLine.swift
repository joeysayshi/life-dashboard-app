import SwiftUI

// MARK: - "Photos to check" when the desktop buddy is poked awake

/// "Photos to check" in the desktop buddy's speech bubble (daily feature, 5 Dec, eleventh; the next
/// idea on the list). When Joey's desktop buddy (Views/Joey/JoeyBuddy.swift) wakes up (it nodded off
/// late at night and you came back, or you poked it awake) or you pet it, and some of the camera's
/// photos still have no "Me" or "Not me" answer, it follows its usual line with a second one in its
/// speech bubble: "3 photos to check".
///
/// Said once: after that it keeps quiet about them until there are more photos than last time, or
/// 30 minutes have passed, so petting it over and over doesn't nag. Kept in memory only.
///
/// It counts the same photos as Visitor history's "Not checked" filter (VisitorUnchecked.count), so
/// it needs the "Not me" labels (TapIn/VisitorNotMe.swift). Only while you're home: the buddy already
/// hides while Away. Read only as far as Tap In goes: the lock, the password, the face check, the
/// tokens, the alerts and the phone check are untouched. Nothing is stored or sent anywhere new.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.buddy.photosLine (off).
@MainActor
enum BuddyPhotosLine {
    nonisolated static let key = "tapIn.buddy.photosLine"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// How long it keeps quiet after saying it, unless more photos come in.
    static let quietFor: TimeInterval = 30 * 60

    /// What it last said, so it only says it once.
    private static var lastCount = 0
    private static var lastSaid = Date.distantPast

    /// How many photos still want a look. 0 when the switch is off, the "Not me" labels are off,
    /// or you're not home.
    static var count: Int {
        guard isOn, VisitorNotMe.isOn, TapIn.shared.state == .home else { return 0 }
        return VisitorUnchecked.count(TapIn.shared.sightings)
    }

    /// The line for the bubble, if it's time to say it ("3 photos to check"), or nil to keep quiet.
    /// Asking for it counts as saying it.
    static func take() -> String? {
        let now = count
        guard now > 0 else {
            // Everything answered: next time there are photos, it says so again.
            lastCount = 0
            return nil
        }
        guard now > lastCount || Date().timeIntervalSince(lastSaid) > quietFor else { return nil }
        lastCount = now
        lastSaid = Date()
        return VisitorUnchecked.title(now)
    }
}

// MARK: - Settings

/// The switch, in Settings, Joey, Voice (under the buddy's badge) and on the Tap In screen's Status
/// panel, under the buddy's badge.
struct BuddyPhotosLineSettings: View {
    @AppStorage(BuddyPhotosLine.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false
    @AppStorage(JoeyBuddy.key) private var buddyOn = true
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Desktop buddy says \u{201C}3 photos to check\u{201D} when it wakes up or is petted", isOn: $isOn)
                .toggleStyle(.switch)
                .help("When the desktop buddy wakes up, is poked awake or is petted, and photos from the camera are still waiting for \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}, it says how many in its speech bubble. Once, then not again for 30 minutes unless more come in.")
            if isOn {
                VStack(alignment: .leading, spacing: 6) {
                    // Reading answers here keeps the count up to date as photos are answered.
                    let count = notMeOn && tapIn.state == .home ? VisitorUnchecked.count(tapIn.sightings) : 0
                    Label(count > 0 ? "Next time it wakes or is petted \u{00B7} \(VisitorUnchecked.title(count))" : "Nothing to check right now",
                          systemImage: count > 0 ? "text.bubble.fill" : "checkmark.circle")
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
        var parts = ["It says it once, then keeps quiet for 30 minutes unless more photos come in. Never while Away."]
        if !buddyOn {
            parts.append("The desktop buddy is hidden: switch it on in Settings, Joey, Voice.")
        }
        if !notMeOn {
            parts.append("Needs \u{201C}Not me\u{201D} labels: turn them on in Visitor history's header, under \u{201C}Seen while you were away\u{201D}.")
        }
        return parts.joined(separator: " ")
    }
}

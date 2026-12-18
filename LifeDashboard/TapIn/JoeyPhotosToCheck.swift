import SwiftUI

// MARK: - Ask Joey "any photos to check?"

/// "Photos to check" in Joey (daily feature, 4 Dec, third; the top idea on the list).
/// Ask Joey "any photos to check?", "did the camera see anyone?" or "anything to check from
/// while I was out?", typed or out loud, and he says how many of the camera's photos still have
/// no "Me" or "Not me" answer, with when the newest and oldest were taken. Then he offers to open
/// them, and "yes" (or "open them", "show me") opens the Tap In screen with Visitor history
/// already on the "Not checked" filter, the same way as the menu bar panel's line
/// (TapIn/MenuBarUnchecked.swift), the welcome screen's link, the ⌘K row and the
/// lifedashboard://photos-to-check link (TapIn/ShortcutPhotosToCheck.swift).
///
/// It's Joey's photos_to_check tool (Services/AssistantTools.swift), only given to him while this
/// is switched on. It counts the same photos as the "Not checked" filter (VisitorUnchecked.count),
/// so it needs the "Not me" labels in Visitor history to be on (TapIn/VisitorNotMe.swift). While
/// Tap In is Away he won't count or open anything, so nothing comes up over the lock and nothing
/// about the photos is said to whoever is at the Mac. Read only: it never changes the face check,
/// the alerts, the lock, the tokens or the phone check, and the photos themselves are never sent
/// to Joey, only the count and the times.
///
/// Off at first. Mac-only settings in UserDefaults: tapIn.joey.photosToCheck (Tap In screen,
/// Status panel, under the Shortcuts one), tapIn.joey.photosToCheck.last (when Joey last opened
/// Visitor history). Nothing is stored or sent anywhere else.
@MainActor
enum JoeyPhotosToCheck {
    nonisolated static let key = "tapIn.joey.photosToCheck"
    nonisolated static let lastKey = "tapIn.joey.photosToCheck.last"

    nonisolated static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// The tool Joey gets while this is switched on.
    nonisolated static func toolDefinition() -> [String: Any] {
        ClaudeAPI.tool("photos_to_check", "The Tap In camera's photos of who was seen while the user was away that still have no \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} answer. Use count for \u{201C}any photos to check?\u{201D}, \u{201C}did the camera see anyone?\u{201D}, \u{201C}how many photos are unanswered?\u{201D} or \u{201C}anything to check from while I was out?\u{201D}. Use open only when the user asks to see them or says yes to your offer: it opens Visitor history on the Not checked filter in Life Dashboard.", [
            "action": ClaudeAPI.choice("What to do", ["count", "open"])
        ], required: ["action"])
    }

    /// "2:14 pm today", "9:05 am yesterday", "Tuesday 3 Dec at 6:40 pm".
    private static func when(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "\(time) today" }
        if calendar.isDateInYesterday(date) { return "\(time) yesterday" }
        return date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)) + " at \(time)"
    }

    /// The photos with no answer yet, newest first.
    private static func unanswered() -> [TapIn.Sighting] {
        let answers = SeenPhotoAnswers.shared
        return TapIn.shared.sightings.filter { answers.answer(for: $0) == .unanswered }
    }

    /// Joey's answer for photos_to_check.
    static func joey(action: String) -> String {
        guard isOn else {
            return "Photos to check in Joey is switched off (Tap In screen, Status panel, \u{201C}Joey can tell me about photos to check\u{201D}). Say so in one short sentence."
        }
        // While Away: nothing counted, nothing opened, nothing said about the photos.
        guard TapIn.shared.state == .home else {
            return "Tap In is Away right now, so photos aren't counted or opened until the user taps back in. Say so in one short sentence and nothing more about the photos."
        }
        guard VisitorNotMe.isOn else {
            return "Photos can't be counted as checked or not yet: \u{201C}Not me\u{201D} labels are off (Tap In screen, \u{201C}Seen while you were away\u{201D}, Visitor history, the \u{201C}Not me\u{201D} labels checkbox). Say so briefly."
        }
        let waiting = unanswered()
        let total = TapIn.shared.sightings.count

        if action == "open" {
            guard !waiting.isEmpty else {
                return "There are no photos to check: every one has a \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} answer, so nothing was opened. Say so in one short sentence."
            }
            UserDefaults.standard.set(Date(), forKey: lastKey)
            // The same route as the menu bar panel's line: a flag the Tap In screen picks up.
            MenuBarUnchecked.shared.openRequested = true
            Router.shared.pane = .tapIn
            TapIn.openMainWindow()
            return "Opened Visitor history on the Not checked filter (\(VisitorUnchecked.title(waiting.count))). Confirm in one short sentence; each photo has \u{201C}It was me\u{201D} and \u{201C}Not me\u{201D}."
        }

        // count
        guard !waiting.isEmpty else {
            if total == 0 {
                return "The camera hasn't kept any photos, so there's nothing to check. Say so in one short sentence."
            }
            return "No photos to check: all \(total) of the camera's photos have a \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} answer. Say so in one short sentence."
        }
        var reply = "\(VisitorUnchecked.title(waiting.count)) (no \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} answer yet)"
        if let newest = waiting.first?.date {
            reply += waiting.count == 1 ? ", taken \(when(newest))" : ", the newest from \(when(newest))"
        }
        if waiting.count > 1, let oldest = waiting.last?.date {
            reply += " and the oldest from \(when(oldest))"
        }
        reply += ". Say the count and the newest time in one or two short sentences, then offer to open them in Visitor history (photos_to_check open, only once the user says yes)."
        return reply
    }
}

// MARK: - Settings

/// The switch, on the Tap In screen's Status panel, under the Shortcuts one.
struct JoeyPhotosToCheckSettings: View {
    @AppStorage(JoeyPhotosToCheck.key) private var isOn = false
    @AppStorage(VisitorNotMe.key) private var notMeOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Joey can tell me about photos to check", isOn: $isOn)
                .toggleStyle(.switch)
                .help("Ask Joey \u{201C}any photos to check?\u{201D} and he says how many have no \u{201C}Me\u{201D} or \u{201C}Not me\u{201D} answer, then offers to open Visitor history on \u{201C}Not checked\u{201D}.")
            if isOn {
                VStack(alignment: .leading, spacing: 4) {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(notMeOn ? Color.secondary : Theme.ember)
                        .fixedSize(horizontal: false, vertical: true)
                    if let last = UserDefaults.standard.object(forKey: JoeyPhotosToCheck.lastKey) as? Date {
                        Text("Joey last opened them \(last.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 20)
            }
        }
    }

    private var note: String {
        guard notMeOn else {
            return "Needs \u{201C}Not me\u{201D} labels: tick it in Visitor history (\u{201C}Seen while you were away\u{201D} below)."
        }
        return "Ask \u{201C}Hey Joey, any photos to check?\u{201D} or type it. He gives the count and when the newest was taken, and opens them only if you say yes. Joey gets the count and times, never the photos. Nothing while you're Away."
    }
}

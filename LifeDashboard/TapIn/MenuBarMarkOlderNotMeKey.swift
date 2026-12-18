import SwiftUI
import AppKit

// MARK: - "All older ones were not me" with the keyboard (Shift-N)

/// Shift-N for "All older ones were not me" (daily feature, 6 Dec, seventeenth; the top idea on the
/// list that this task can reach). The partner of Shift-M (TapIn/MenuBarMarkOlderKeys.swift): when
/// the menu bar strip's keys are on (TapIn/MenuBarAnswerKeys.swift) and the "All older ones were me"
/// link is on (TapIn/MenuBarMarkOlder.swift), Shift-N answers "Not me" for every older photo in one
/// go, for clearing a backlog of real visitors (a cleaner, a friend, a delivery) without pressing N
/// on each one. The line under "Older: 5" then reads "Marked 5 older photos “Not me” · Undo" for
/// 20 seconds, and Undo or Z takes the "Not me" off again for every one still marked "Not me". If a
/// single photo was answered with M or N after that, Z undoes that one first (Z always undoes
/// whichever came last). The keys hint under the strip gains "⇧N Older not me" while an older photo
/// is waiting. It has its own checkbox, so Shift-M can be on without it.
///
/// It goes through MenuBarMarkOlder.markAll(as: .notMe) and .undo, so the same rules hold: only
/// while home, only photos from before you last left that have no answer yet (this time away's
/// photos and ones already answered are left alone), and it's all just labels. A "Not me" label
/// doesn't send or start anything: the photos stay in Visitor history under "Not me" as they would
/// after pressing N. The keys only count while the strip is showing and the menu bar panel is in
/// front, never while typing in a box, and never with ⌘, ⌥ or ⌃ held (the same checks as M, N and
/// Z). The lock, the password, the face check, the tokens, the alerts and the phone check are
/// untouched, and nothing new is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.markOlderNotMeKey (Settings,
/// General, "Menu bar panel", under the Shift-M checkbox; shown once the link and the strip's keys
/// are on).
@MainActor
enum MenuBarMarkOlderNotMeKey {
    nonisolated static let key = "tapIn.menuBar.markOlderNotMeKey"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false)
            && MenuBarMarkOlder.isOn && MenuBarAnswerKeys.isOn
    }

    /// Called by MenuBarAnswerKeys once it knows the strip is open, the panel is in front and you're
    /// home. Returns true when the key was used here, false to let M / N / Z do their usual thing.
    static func handle(key: String, shift: Bool) -> Bool {
        guard isOn else { return false }
        let model = MenuBarMarkOlder.shared
        switch key {
        case "n" where shift:
            // Shift-N with nothing older waiting does nothing (and doesn't answer the first photo either).
            guard VisitorNotMe.isOn, !model.waitingOlder().isEmpty else { return true }
            model.markAll(as: .notMe)
            return true
        case "z":
            // Undo whichever came last: the bulk mark or a single M / N answer in the strip. The same
            // rule as Shift-M's Z, so it works when only this checkbox is on.
            guard !model.lastMarked.isEmpty else { return false }
            if let single = MenuBarAnswerStrip.shared.last, let bulk = model.markedAt, single.date > bulk {
                return false
            }
            model.undo()
            return true
        default:
            return false
        }
    }
}

/// "⇧N Older not me" in the keys hint under the strip, while an older photo is waiting.
struct MenuBarMarkOlderNotMeKeyHint: View {
    let waiting: [TapIn.Sighting]
    @AppStorage(MenuBarMarkOlderNotMeKey.key) private var isOn = false
    @AppStorage(MenuBarMarkOlder.key) private var linkOn = false
    @AppStorage(MenuBarAnswerBacklog.key) private var backlogOn = false

    var body: some View {
        if isOn && linkOn && backlogOn && waiting.contains(where: { MenuBarAnswerBacklog.isOlder($0) }) {
            HStack(spacing: 3) {
                Text("\u{21E7}N")
                    .font(.caption2.monospaced().weight(.semibold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08)))
                Text("Older not me")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .help("Shift-N answers \u{201C}Not me\u{201D} for every older photo with no answer yet. Z undoes it.")
            .transition(.opacity)
        }
    }
}

// MARK: - Settings

/// The checkbox under Shift-M's (Settings, General, "Menu bar panel"). Shown once the "All older ones
/// were me" link and the strip's keys are on; it doesn't need Shift-M itself.
struct MenuBarMarkOlderNotMeKeySettings: View {
    @AppStorage(MenuBarMarkOlderNotMeKey.key) private var isOn = false
    @AppStorage(MenuBarMarkOlder.key) private var linkOn = false
    @AppStorage(MenuBarAnswerKeys.key) private var keysOn = false
    @AppStorage(MenuBarAnswerBacklog.key) private var backlogOn = false
    @AppStorage(MenuBarAnswerPeek.key) private var peekOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn && stripOn && peekOn && backlogOn && linkOn && keysOn {
            Toggle("Shift-N for \u{201C}All older ones were not me\u{201D}, Z to undo it", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("While the strip is open in the menu bar panel, Shift-N answers \u{201C}Not me\u{201D} for every photo from before you last left with no answer yet, for clearing a backlog of real visitors. Z undoes it. Only labels; the lock and alerts are unchanged.")
        }
    }
}

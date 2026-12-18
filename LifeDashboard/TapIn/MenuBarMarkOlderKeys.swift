import SwiftUI
import AppKit

// MARK: - "All older ones were me" with the keyboard (Shift-M)

/// "All older ones were me" with the keyboard too (daily feature, 6 Dec, sixteenth; the top idea on
/// the list that this task can reach). When the menu bar strip's keys are on
/// (TapIn/MenuBarAnswerKeys.swift) and the "All older ones were me" link is on
/// (TapIn/MenuBarMarkOlder.swift), Shift-M answers "Me" for every older photo in one go, exactly
/// like clicking the link, and Z undoes it like the link's Undo. If a single photo was answered with
/// M or N after that, Z undoes that one first (Z always undoes whichever came last). The keys hint
/// under the strip gains "⇧M All older" while an older photo is waiting.
///
/// It goes through MenuBarMarkOlder.markAll and .undo, so the same rules hold: only while home,
/// only photos from before you last left that have no answer yet, Undo only takes the "Me" off ones
/// still marked "Me", and it's all just labels. The keys only count while the strip is showing and
/// the menu bar panel is in front, never while typing in a box, and never with ⌘, ⌥ or ⌃ held (the
/// same checks as M, N and Z). The lock, the password, the face check, the tokens, the alerts and
/// the phone check are untouched, and nothing new is stored or sent anywhere.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.menuBar.markOlderKey (Settings, General,
/// "Menu bar panel", under the "All older ones were me" checkbox; shown once that and the strip's
/// keys are on).
@MainActor
enum MenuBarMarkOlderKeys {
    nonisolated static let key = "tapIn.menuBar.markOlderKey"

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
        case "m" where shift:
            // Shift-M with nothing older waiting does nothing (and doesn't answer the first photo either).
            guard VisitorNotMe.isOn, !model.waitingOlder().isEmpty else { return true }
            model.markAll()
            return true
        case "z":
            // Undo whichever came last: the bulk "Me" or a single M / N answer in the strip.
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

/// "⇧M All older" in the keys hint under the strip, while an older photo is waiting.
struct MenuBarMarkOlderKeysHint: View {
    let waiting: [TapIn.Sighting]
    @AppStorage(MenuBarMarkOlderKeys.key) private var isOn = false
    @AppStorage(MenuBarMarkOlder.key) private var linkOn = false
    @AppStorage(MenuBarAnswerBacklog.key) private var backlogOn = false

    var body: some View {
        if isOn && linkOn && backlogOn && waiting.contains(where: { MenuBarAnswerBacklog.isOlder($0) }) {
            HStack(spacing: 3) {
                Text("\u{21E7}M")
                    .font(.caption2.monospaced().weight(.semibold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08)))
                Text("All older")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .help("Shift-M answers \u{201C}Me\u{201D} for every older photo with no answer yet, like the \u{201C}All older ones were me\u{201D} link. Z undoes it.")
            .transition(.opacity)
        }
    }
}

// MARK: - Settings

/// The checkbox under "All older ones were me" (Settings, General, "Menu bar panel"). Shown once that
/// link and the strip's keys are on.
struct MenuBarMarkOlderKeysSettings: View {
    @AppStorage(MenuBarMarkOlderKeys.key) private var isOn = false
    @AppStorage(MenuBarMarkOlder.key) private var linkOn = false
    @AppStorage(MenuBarAnswerKeys.key) private var keysOn = false
    @AppStorage(MenuBarAnswerBacklog.key) private var backlogOn = false
    @AppStorage(MenuBarAnswerPeek.key) private var peekOn = false
    @AppStorage(MenuBarAnswerStrip.key) private var stripOn = false
    @AppStorage(MenuBarUnchecked.key) private var lineOn = false

    var body: some View {
        if lineOn && stripOn && peekOn && backlogOn && linkOn && keysOn {
            Toggle("Shift-M for \u{201C}All older ones were me\u{201D}, Z to undo it", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("While the strip is open in the menu bar panel, Shift-M answers \u{201C}Me\u{201D} for every older photo with no answer yet, and Z undoes it. Only labels; the lock and alerts are unchanged.")
        }
    }
}

import SwiftUI
import AppKit

// MARK: - Shift-X to hide the morning brief's skip day nudge until tomorrow

/// Shift-X for the × in the brief's skip day nudge (daily feature, 11 Dec; the top idea on the list
/// this task can reach). On the first tap of the day the brief can show an amber strip, "Friday: your
/// usual skip day for Gym" (TapIn/MorningBriefSkipDay.swift), with "Tick it" (Shift-T, in
/// TapIn/MorningBriefSkipDayKey.swift) and × to hide it until tomorrow. With this on, the top row's ×
/// gets a small "⇧X" cap, and Shift-X hides that habit's nudge until tomorrow, exactly like clicking
/// the ×: here, under the welcome's habit chips and on the Today screen (they share one list). If more
/// than one habit is listed, the next one gets the cap, so each press hides one.
///
/// Why Shift-X: it sits next to Shift-T on the keyboard, plain letters are left alone ("n" says
/// goodnight; Space, M and N belong to the bigger photo look), and nothing else on the welcome uses X.
///
/// It only hides a nudge; it never ticks or unticks a habit and never deletes anything. Hiding lasts
/// until tomorrow, the same as the ×. It works out what's listed fresh each time (the same check the
/// strip uses), never counts while typing in a box (the welcome's key handler hands keys to the box
/// first), with ⌘, ⌥ or ⌃ held, on a held-down key repeat, or while a photo is open big. The welcome
/// only shows after you've tapped in, so the lock, the password, the face check, the tokens, the alerts
/// and the phone check are untouched, and nothing new is stored or sent.
///
/// Off at first. Mac-only setting in UserDefaults: welcome.brief.usualSkipDay.hideKey (the checkbox on
/// the Tap In screen, "Customise the welcome screen", "First tap of the day", under "Shift-T for
/// "Tick it""). It needs the brief and the nudge switched on.
@MainActor
final class MorningBriefSkipDayHideKey {
    static let shared = MorningBriefSkipDayHideKey()

    nonisolated static let key = "welcome.brief.usualSkipDay.hideKey"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false)
            && UserDefaults.standard.bool(forKey: MorningBriefSkipDay.key)
            && MorningBrief.shared.isOn
    }

    private init() {}

    /// Called by the welcome window's key handler (TapIn/TapInWindows.swift), which has already
    /// checked it's the welcome window and that you're not typing. Returns true when the key was used.
    /// It borrows the strip's "today" and list from the Shift-T helper, so both keys always agree.
    func handle(_ event: NSEvent) -> Bool {
        guard Self.isOn, TapIn.shared.state == .home,
              let today = MorningBriefSkipDayKey.shared.today else { return false }
        guard event.charactersIgnoringModifiers?.lowercased() == "x" else { return false }
        // Shift-X only (Caps Lock is fine); with ⌘, ⌥ or ⌃ the key isn't for the welcome.
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.shift), flags.intersection([.command, .option, .control]).isEmpty else { return false }
        // The bigger look keeps its own keys while it's open.
        if WelcomeBigLook.shared.isOpen { return false }
        guard let first = MorningBriefSkipDayKey.shared.listed().first else { return false }
        // A held-down key only counts once, so it can't run through the whole list.
        guard !event.isARepeat else { return true }
        let hidden = UserDefaults.standard.string(forKey: TodayUsualSkipDay.hiddenKey) ?? ""
        withAnimation(.easeOut(duration: 0.2)) {
            // The same "hide until tomorrow" list the × writes, so @AppStorage views update at once.
            UserDefaults.standard.set(TodayUsualSkipDay.hiding(first.habit.id, today: today, in: hidden),
                                      forKey: TodayUsualSkipDay.hiddenKey)
        }
        WelcomeWindow.shared.stayOpen()
        return true
    }
}

// MARK: - The key cap

/// The small "⇧X" cap next to the top row's ×. Shows nothing when the key is off.
struct MorningBriefSkipDayHideKeyCap: View {
    let habitName: String

    @AppStorage(MorningBriefSkipDayHideKey.key) private var isOn = false

    var body: some View {
        if isOn {
            WelcomeSeenMarkAllKeyCap(key: "\u{21E7}X")
                .help("Shift-X hides the nudge for \(habitName) until tomorrow, like the \u{00D7}")
                .accessibilityLabel("Shortcut Shift X")
        }
    }
}

// MARK: - Settings

/// The checkbox under "Shift-T for "Tick it"" (TapIn/MorningBrief.swift).
struct MorningBriefSkipDayHideKeySettings: View {
    @AppStorage(MorningBriefSkipDayHideKey.key) private var isOn = false
    @AppStorage(MorningBriefSkipDay.key) private var nudgeOn = false
    @ObservedObject private var brief = MorningBrief.shared

    var body: some View {
        Toggle("Shift-X to hide it until tomorrow, like \u{00D7}", isOn: $isOn)
            .toggleStyle(.checkbox)
            .disabled(!brief.isOn || !nudgeOn)
            .padding(.leading, 28)
            .help("In the brief's skip day nudge, Shift-X hides the top habit's nudge until tomorrow, like its \u{00D7} (here, under the habits and on Today); press again for the next one. Never ticks anything. Never while typing or with a photo open big. Nothing is sent anywhere.")
    }
}

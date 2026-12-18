import SwiftUI
import AppKit

// MARK: - Shift-T for "Tick it" in the morning brief's skip day nudge

/// Shift-T for "Tick it" (daily feature, 11 Dec; the top idea on the list this task can reach).
/// On the first tap of the day the brief can show an amber strip, "Friday: your usual skip day for
/// Gym" (TapIn/MorningBriefSkipDay.swift). With this on, the top row's "Tick it" gets a small "⇧T"
/// cap, and Shift-T ticks that habit for today, exactly like clicking the button. If more than one
/// habit is listed, the ticked one leaves the strip and the next one gets the cap, so each press
/// ticks one habit.
///
/// Why Shift-T: plain letters are left alone ("n" says goodnight, and Space, M and N belong to the
/// bigger photo look), and nothing else on the welcome uses Shift-T.
///
/// A key only ever ticks a habit still shown in the strip as not done; it never unticks one. It works
/// out what's listed fresh each time (the same check the strip uses, with the same "hide until
/// tomorrow" list), so a habit already ticked or closed with × is never touched. It never counts while
/// typing in a box (the welcome's key handler hands keys to the box first), with ⌘, ⌥ or ⌃ held, on a
/// held-down key repeat, or while a photo is open big. "Tick it" is the same store.toggleHabit as the
/// chips, so it syncs like any tick. The welcome only shows after you've tapped in, so the lock, the
/// password, the face check, the tokens, the alerts and the phone check are untouched, and nothing new
/// is stored or sent.
///
/// Off at first. Mac-only setting in UserDefaults: welcome.brief.usualSkipDay.key (the checkbox on the
/// Tap In screen, "Customise the welcome screen", "First tap of the day", under "Nudge me on a habit's
/// usual skip day"). It needs the brief and that nudge switched on.
@MainActor
final class MorningBriefSkipDayKey: ObservableObject {
    static let shared = MorningBriefSkipDayKey()

    nonisolated static let key = "welcome.brief.usualSkipDay.key"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false)
            && UserDefaults.standard.bool(forKey: MorningBriefSkipDay.key)
            && MorningBrief.shared.isOn
    }

    /// The brief's "today" while its strip is on screen, so the key ticks the same day the strip
    /// shows. Memory only; nil when the strip isn't up.
    private(set) var today: Date? = nil

    private init() {}

    /// The strip appeared (or went away, with nil).
    func offer(today: Date?) {
        self.today = today
    }

    /// The welcome closed.
    func forget() {
        today = nil
    }

    /// What the strip lists right now, worked out fresh (the same check it uses).
    func listed() -> [TodayUsualSkipDay.Item] {
        guard let today, MorningBriefSkipDay.shared.inBrief else { return [] }
        let hidden = UserDefaults.standard.string(forKey: TodayUsualSkipDay.hiddenKey) ?? ""
        return TodayUsualSkipDay.items(AppStore.shared, hidden: hidden, today: today)
    }

    /// Called by the welcome window's key handler (TapIn/TapInWindows.swift), which has already
    /// checked it's the welcome window and that you're not typing. Returns true when the key was used.
    func handle(_ event: NSEvent) -> Bool {
        guard Self.isOn, TapIn.shared.state == .home, let today else { return false }
        guard event.charactersIgnoringModifiers?.lowercased() == "t" else { return false }
        // Shift-T only (Caps Lock is fine); with ⌘, ⌥ or ⌃ the key isn't for the welcome.
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.shift), flags.intersection([.command, .option, .control]).isEmpty else { return false }
        // The bigger look keeps its own keys while it's open.
        if WelcomeBigLook.shared.isOpen { return false }
        guard let first = listed().first else { return false }
        // A held-down key only counts once, so it can't run through the whole list.
        guard !event.isARepeat else { return true }
        withAnimation(.spring(duration: 0.3)) {
            AppStore.shared.toggleHabit(first.habit.id, on: today)
        }
        WelcomeWindow.shared.stayOpen()
        return true
    }
}

// MARK: - The key cap

/// The small "⇧T" cap next to the top row's "Tick it". Shows nothing when the key is off.
struct MorningBriefSkipDayKeyCap: View {
    let habitName: String

    @AppStorage(MorningBriefSkipDayKey.key) private var isOn = false

    var body: some View {
        if isOn {
            WelcomeSeenMarkAllKeyCap(key: "\u{21E7}T")
                .help("Shift-T ticks \(habitName) for today, like \u{201C}Tick it\u{201D}")
                .accessibilityLabel("Shortcut Shift T")
        }
    }
}

// MARK: - Settings

/// The checkbox under "Nudge me on a habit's usual skip day" (TapIn/MorningBrief.swift).
struct MorningBriefSkipDayKeySettings: View {
    @AppStorage(MorningBriefSkipDayKey.key) private var isOn = false
    @AppStorage(MorningBriefSkipDay.key) private var nudgeOn = false
    @ObservedObject private var brief = MorningBrief.shared

    var body: some View {
        Toggle("Shift-T for \u{201C}Tick it\u{201D}", isOn: $isOn)
            .toggleStyle(.checkbox)
            .disabled(!brief.isOn || !nudgeOn)
            .padding(.leading, 28)
            .help("In the brief's skip day nudge, Shift-T ticks the top habit for today, like its \u{201C}Tick it\u{201D} button; press again for the next one. Never while typing or with a photo open big. Only ticks; nothing is sent anywhere.")
    }
}

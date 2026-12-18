import SwiftUI
import AppKit

// MARK: - Shift-number for "I did it" on the welcome's Missed yesterday block

/// Keys for "I did it" (daily feature, 11 Dec; the top idea on the list). The welcome's amber
/// "Missed yesterday" block (TapIn/WelcomeMissedYesterday.swift) lists the habits you didn't tick
/// yesterday. With this on, each of its rows gets a small key cap ("⇧1", "⇧2" …) next to its
/// "I did it" button, and Shift with that number ticks the habit for yesterday, exactly like
/// clicking the button.
///
/// Why Shift: plain 1 to 8 already open apps from the welcome's launchpad, so they're left alone.
/// Nothing else on the welcome uses Shift with a number.
///
/// The numbers stay put while the welcome is open: when you fix one habit its row goes away, but the
/// others keep their numbers, so pressing ⇧1 twice can never tick a second habit by accident. They're
/// handed out again the next time the welcome opens.
///
/// "I did it" uses the same store.toggleHabit as the week circles, so it syncs like any tick. A key
/// only ever ticks a habit that is still listed as missed; it never unticks one. It never counts while
/// typing in a box (the welcome's key handler hands keys to the box first), with ⌘, ⌥ or ⌃ held, on a
/// held-down key repeat, or while a photo is open big. The welcome only shows after you've tapped in,
/// so the lock, the password, the face check, the tokens, the alerts and the phone check are
/// untouched, and nothing new is stored or sent.
///
/// Off at first. Mac-only setting in UserDefaults: welcome.habits.missedYesterday.keys (the checkbox
/// on the Tap In screen, "Customise the welcome screen", "Today's habits", under "Show habits missed
/// yesterday"). It needs that block switched on.
@MainActor
final class WelcomeMissedYesterdayKeys: ObservableObject {
    static let shared = WelcomeMissedYesterdayKeys()

    nonisolated static let key = "welcome.habits.missedYesterday.keys"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false)
            && UserDefaults.standard.bool(forKey: WelcomeMissedYesterday.key)
    }

    /// The habits in the order their numbers were handed out while this welcome is open.
    /// A fixed habit keeps its place (as a gap), so the others keep their numbers. Memory only.
    @Published private(set) var order: [UUID] = []

    /// The welcome's "today", from the block, so "yesterday" means the same day it shows. Memory only.
    private var today: Date? = nil

    /// The top-row number keys, 1 to 9, by key code (the same on every keyboard layout).
    private static let digitKeyCodes: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]

    private init() {}

    /// The block says what it is listing (called when it appears and whenever the list changes).
    func offer(_ items: [TodayMissedYesterday.Item], today: Date) {
        self.today = today
        let new = items.map(\.habit.id).filter { !order.contains($0) }
        if !new.isEmpty { order.append(contentsOf: new) }
    }

    /// The welcome closed: the numbers start again next time.
    func forget() {
        today = nil
        order = []
    }

    /// What is missed right now, worked out fresh each time (the same check the block uses), so a
    /// habit already fixed or closed with × is never touched by a key.
    private func missedNow() -> [TodayMissedYesterday.Item] {
        guard let today else { return [] }
        let dismissed = UserDefaults.standard.string(forKey: HabitMissedYesterday.dismissedKey) ?? ""
        return TodayMissedYesterday.missed(AppStore.shared, dismissed: dismissed, today: today)
    }

    /// The number shown next to a habit's "I did it", if it has one from 1 to 9.
    func number(for id: UUID) -> Int? {
        guard Self.isOn, let index = order.firstIndex(of: id), index < 9 else { return nil }
        return index + 1
    }

    /// The numbers of the habits still missed, smallest first (for the "Keys" card).
    var listedNumbers: [Int] {
        guard Self.isOn else { return [] }
        let missed = Set(missedNow().map(\.habit.id))
        return order.enumerated()
            .filter { missed.contains($0.element) && $0.offset < 9 }
            .map { $0.offset + 1 }
    }

    /// Called by the welcome window's key handler (TapIn/TapInWindows.swift), which has already
    /// checked it's the welcome window and that you're not typing. Returns true when the key was used.
    func handle(_ event: NSEvent) -> Bool {
        guard Self.isOn, TapIn.shared.state == .home, !order.isEmpty else { return false }
        guard let number = Self.digitKeyCodes[event.keyCode] else { return false }
        // Shift and a number only (Caps Lock is fine); plain numbers stay the launchpad's.
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.shift) else { return false }
        guard flags.intersection([.command, .option, .control]).isEmpty else { return false }
        // The bigger look keeps its own keys while it's open.
        if WelcomeBigLook.shared.isOpen { return false }
        guard number <= order.count else { return false }
        let id = order[number - 1]
        // Already fixed (or closed with ×): the key does nothing, but it's still ours, so no beep.
        // A held-down key only counts once, so it can't untick what it just ticked.
        guard !event.isARepeat, let item = missedNow().first(where: { $0.habit.id == id }) else { return true }
        withAnimation(.easeOut(duration: 0.25)) {
            AppStore.shared.toggleHabit(id, on: item.day)
        }
        WelcomeWindow.shared.stayOpen()
        return true
    }
}

// MARK: - The key cap

/// The small "⇧1" cap next to a row's "I did it". Shows nothing when the keys are off.
struct WelcomeMissedYesterdayKeyCap: View {
    let habitID: UUID

    @ObservedObject private var keys = WelcomeMissedYesterdayKeys.shared
    @AppStorage(WelcomeMissedYesterdayKeys.key) private var isOn = false

    var body: some View {
        let _ = (keys.order, isOn)
        if let number = keys.number(for: habitID) {
            WelcomeSeenMarkAllKeyCap(key: "\u{21E7}\(number)")
                .help("Shift-\(number) does the same as \u{201C}I did it\u{201D}")
                .accessibilityLabel("Shortcut Shift \(number)")
        }
    }
}

// MARK: - Settings

/// The checkbox under "Show habits missed yesterday" (TapIn/WelcomeMissedYesterday.swift).
struct WelcomeMissedYesterdayKeysSettings: View {
    @AppStorage(WelcomeMissedYesterdayKeys.key) private var isOn = false
    @AppStorage(WelcomeMissedYesterday.key) private var blockOn = false

    var body: some View {
        Toggle("Keys for \u{201C}I did it\u{201D}: Shift-1, Shift-2 \u{2026} for each missed habit", isOn: $isOn)
            .toggleStyle(.checkbox)
            .disabled(!blockOn)
            .padding(.leading, 28)
            .help("On the welcome, Shift with a habit's number ticks it for yesterday, like its \u{201C}I did it\u{201D} button. Plain numbers still open launchpad apps. Never while typing or with a photo open big. Only ticks; nothing is sent anywhere.")
    }
}

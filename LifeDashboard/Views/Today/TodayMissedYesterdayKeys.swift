import SwiftUI
import AppKit

// MARK: - Shift-number for "I did it" on Today's Missed yesterday block

/// Keys for "I did it" on Today (daily feature, 11 Dec; the top idea on the list). The welcome already
/// has Shift-1, Shift-2 … for its Missed yesterday block (TapIn/WelcomeMissedYesterdayKeys.swift); this
/// brings the same keys to the amber "Missed yesterday" block at the bottom of the Today screen's
/// Habits panel (Views/Today/TodayMissedYesterday.swift). With this on, each row gets a small key cap
/// ("⇧1", "⇧2" …) next to its "I did it" button, and Shift with that number ticks the habit for
/// yesterday, exactly like clicking the button.
///
/// The keys only count while the block is showing in the window in front, never while typing in a box
/// (the ⌘K box, Quick add and so on), with ⌘, ⌥ or ⌃ held, or on a held-down key repeat. Shift is used
/// so a plain number typed anywhere is left alone.
///
/// The numbers stay put while the block is showing: when you fix one habit its row goes away, but the
/// others keep their numbers, so pressing ⇧1 twice can never tick a second habit by accident. They
/// start again when the block goes away or a new day begins.
///
/// "I did it" uses the same store.toggleHabit as the week circles, so it syncs like any tick. A key only
/// ever ticks a habit that is still listed as missed (worked out fresh on every press); it never unticks
/// one, and never touches one closed with ×. Tap In is untouched, and nothing new is stored or sent.
///
/// Off at first. Mac-only setting in UserDefaults: today.habits.missedYesterday.keys (Settings, General,
/// "Habits", right under "Habits missed yesterday on Today"). It needs that block switched on.
@MainActor
final class TodayMissedYesterdayKeys: ObservableObject {
    static let shared = TodayMissedYesterdayKeys()

    nonisolated static let key = "today.habits.missedYesterday.keys"

    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? false)
            && UserDefaults.standard.bool(forKey: TodayMissedYesterday.onKey)
    }

    /// The habits in the order their numbers were handed out while the block is showing.
    /// A fixed habit keeps its place (as a gap), so the others keep their numbers. Memory only.
    @Published private(set) var order: [UUID] = []

    /// The day the numbers were handed out on, so a new day starts them again. Memory only.
    private var orderDay: Date? = nil

    /// The invisible view inside the block. Weak, so a block that goes away is let go.
    private weak var catcher: NSView?
    private var monitor: Any?

    /// The top-row number keys, 1 to 9, by key code (the same on every keyboard layout).
    private static let digitKeyCodes: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]

    private init() {}

    // MARK: Numbers

    /// The block says what it is listing (when it appears and whenever the list changes).
    func offer(_ items: [TodayMissedYesterday.Item]) {
        let today = Calendar.current.startOfDay(for: Date())
        if orderDay != today {
            orderDay = today
            order = []
        }
        let new = items.map(\.habit.id).filter { !order.contains($0) }
        if !new.isEmpty { order.append(contentsOf: new) }
    }

    /// The number shown next to a habit's "I did it", if it has one from 1 to 9.
    func number(for id: UUID) -> Int? {
        guard Self.isOn, let index = order.firstIndex(of: id), index < 9 else { return nil }
        return index + 1
    }

    /// What is missed right now, worked out fresh each time (the same check the block uses).
    private func missedNow() -> [TodayMissedYesterday.Item] {
        let dismissed = UserDefaults.standard.string(forKey: HabitMissedYesterday.dismissedKey) ?? ""
        return TodayMissedYesterday.missed(AppStore.shared, dismissed: dismissed)
    }

    // MARK: Listening

    /// The block appeared in a window: listen for Shift and a number there.
    func attach(_ view: NSView) {
        catcher = view
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated { TodayMissedYesterdayKeys.shared.handle(event) }
            // A key used here stops here; everything else carries on as normal.
            return handled ? nil : event
        }
    }

    /// The block went away (or the keys were switched off): stop listening.
    func detach(_ view: NSView?) {
        // Only the block that is listening can stop it (a second copy going away leaves it be).
        if let view, let catcher, view !== catcher { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        catcher = nil
    }

    /// The block went away: the numbers start again next time it shows.
    func forget() {
        order = []
        orderDay = nil
    }

    /// Returns true when the key was used here.
    private func handle(_ event: NSEvent) -> Bool {
        guard Self.isOn, !order.isEmpty else { return false }
        guard let number = Self.digitKeyCodes[event.keyCode] else { return false }
        // Only while the block is in the window in front, and never while typing in a box.
        guard let catcher, let window = catcher.window, event.window === window, window.isKeyWindow,
              !catcher.isHiddenOrHasHiddenAncestor else { return false }
        if window.firstResponder is NSText { return false }
        // Shift and a number only (Caps Lock is fine); plain numbers are left alone.
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.shift) else { return false }
        guard flags.intersection([.command, .option, .control]).isEmpty else { return false }
        guard number <= order.count else { return false }
        let id = order[number - 1]
        // Already fixed (or closed with ×): the key does nothing, but it's still ours, so no beep.
        // A held-down key only counts once, so it can't untick what it just ticked.
        guard !event.isARepeat, let item = missedNow().first(where: { $0.habit.id == id }) else { return true }
        withAnimation(.easeOut(duration: 0.25)) {
            AppStore.shared.toggleHabit(id, on: item.day)
        }
        return true
    }
}

/// An invisible view inside Today's Missed yesterday block that tells TodayMissedYesterdayKeys
/// which window it's in.
struct TodayMissedYesterdayKeysCatcher: NSViewRepresentable {
    final class Catcher: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let inWindow = window != nil
            MainActor.assumeIsolated {
                if inWindow { TodayMissedYesterdayKeys.shared.attach(self) } else { TodayMissedYesterdayKeys.shared.detach(self) }
            }
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher(frame: .zero) }
    func updateNSView(_ nsView: Catcher, context: Context) {}
    static func dismantleNSView(_ nsView: Catcher, coordinator: ()) {
        MainActor.assumeIsolated { TodayMissedYesterdayKeys.shared.detach(nsView) }
    }
}

// MARK: - The key cap

/// The small "⇧1" cap next to a row's "I did it". Shows nothing when the keys are off.
struct TodayMissedYesterdayKeyCap: View {
    let habitID: UUID

    @ObservedObject private var keys = TodayMissedYesterdayKeys.shared
    @AppStorage(TodayMissedYesterdayKeys.key) private var isOn = false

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

/// The checkbox in Settings, General, "Habits", under "Habits missed yesterday on Today".
struct TodayMissedYesterdayKeysSettings: View {
    @AppStorage(TodayMissedYesterdayKeys.key) private var isOn = false
    @AppStorage(TodayMissedYesterday.onKey) private var blockOn = false

    var body: some View {
        Toggle("Keys for \u{201C}I did it\u{201D}: Shift-1, Shift-2 \u{2026} for each missed habit", isOn: $isOn)
            .disabled(!blockOn)
            .padding(.leading, 20)
            .help("On the Today screen, Shift with a habit's number ticks it for yesterday, like its \u{201C}I did it\u{201D} button. Only while the Today screen is in front, never while typing. Only ticks; nothing is sent anywhere.")
    }
}

import SwiftUI
import AppKit

// MARK: - ⌘↩ "Show Its Keys Card" on the screen rows in the ⌘K box

/// A "Keys" action on the screen rows in the ⌘K box (daily feature, 12 Dec; the top idea on the list
/// that this task can reach). The two screens that have a Keys card get one more thing to do in the
/// search box:
///
/// - the "Today" row (in "Go to"): Return goes to Today as before, and ⌘↩ goes to Today and opens its
///   Keys card (Views/Today/TodayKeysCard.swift) in one go;
/// - "Show the welcome screen": Return shows the welcome as before, and ⌘↩ shows it with its Keys card
///   open (TapIn/WelcomeKeysCard.swift).
///
/// The bar along the bottom of the box says "Show Its Keys Card ⌘↩" while one of those rows is picked,
/// and ⌘K lists it with the row's other actions. If that screen's card is switched off, the action
/// switches just that card on first (a small note says so), the same as "Show the Keys Card" does.
///
/// The cards are only lists of keys: they change nothing and store nothing. The lock, the password, the
/// face check, the tokens, the alerts and the phone check are untouched, nothing is sent anywhere, and
/// the action does nothing while Tap In is Away.
///
/// Off at first. Mac-only setting in UserDefaults: palette.keysCards.screenAction (Settings, Search,
/// "Keys cards from the search box").
@MainActor
enum KeysCardsScreenAction {
    nonisolated static let key = "palette.keysCards.screenAction"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    static let title = "Show Its Keys Card"
    static let symbol = "keyboard"

    /// The ⌘↩ action for a screen row in "Go to": only Today has a Keys card.
    static func actions(for pane: Pane) -> [PaletteAction] {
        guard isOn, pane == .today else { return [] }
        return [PaletteAction(title: title, symbol: symbol) { showToday() }]
    }

    /// The ⌘↩ action for "Show the welcome screen".
    static func welcomeActions() -> [PaletteAction] {
        guard isOn else { return [] }
        return [PaletteAction(title: title, symbol: symbol) { showWelcome() }]
    }

    // MARK: Doing it

    private static func showToday() {
        guard TapIn.shared.state != .away else { return }
        let switchedOn = switchOnIfOff(TodayKeysCard.key)
        let wasHere = Router.shared.pane == .today
        Router.shared.pane = .today
        TapIn.openMainWindow()
        // Let the box close (and the Today screen appear) first, so the card isn't hidden behind it.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: wasHere ? 250_000_000 : 600_000_000)
            guard TapIn.shared.state != .away, Router.shared.pane == .today else { return }
            TodayKeysCard.shared.open()
            if switchedOn { LauncherHUD.show("Today's Keys card switched on", symbol: symbol) }
        }
    }

    private static func showWelcome() {
        guard TapIn.shared.state != .away else { return }
        let switchedOn = switchOnIfOff(WelcomeKeysCard.key)
        WelcomeWindow.shared.show(awayFor: nil)
        // Give the welcome a moment to come up before the card does.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard TapIn.shared.state == .home, WelcomeWindow.shared.isShowing else { return }
            WelcomeKeysCard.shared.open()
            if switchedOn { LauncherHUD.show("The welcome's Keys card switched on", symbol: symbol) }
        }
    }

    /// Turns a card's switch on if it's off. True when it did.
    private static func switchOnIfOff(_ key: String) -> Bool {
        let on = UserDefaults.standard.object(forKey: key) as? Bool ?? false
        if !on { UserDefaults.standard.set(true, forKey: key) }
        return !on
    }
}

// MARK: - Settings

/// The switch, in Settings, Search, "Keys cards from the search box", under "Type "keys" for the Keys cards".
struct KeysCardsScreenActionSettings: View {
    @AppStorage(KeysCardsScreenAction.key) private var isOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("\u{2318}\u{21A9} on the Today and welcome rows opens that screen's Keys card", isOn: $isOn)
                .help("Pick \u{201C}Today\u{201D} or \u{201C}Show the welcome screen\u{201D} in the search box and press \u{2318}\u{21A9} to go there with its Keys card already open. Return still just goes there.")
            if isOn {
                Text("Shown as \u{201C}Show Its Keys Card \u{2318}\u{21A9}\u{201D} along the bottom of the box. Switches that screen's card on if it's off. Never while Away.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
                // "Try them both:" links to the two "Try it"s, when switched on (KeysCardsTryBoth.swift).
                KeysCardsTryBothLine()
            }
        }
    }
}

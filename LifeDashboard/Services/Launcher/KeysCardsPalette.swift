import SwiftUI
import AppKit

// MARK: - "Keys cards" in the ⌘K box

/// "Keys cards" in the ⌘K box (daily feature, 12 Dec; the top idea on the list that this task can reach).
/// Type "keys" (or "shortcuts", "cheat sheet") in the search box and two rows come up:
///
/// - "Show the Keys Card": opens the Keys card for the screen you're on. While the welcome is up that's
///   the welcome's card (TapIn/WelcomeKeysCard.swift); otherwise it's Today's (Views/Today/TodayKeysCard.swift),
///   going to the Today screen first if you're somewhere else. If that card is switched off, Return
///   switches just that card on and shows it (the subtitle says so first).
/// - "Keys Cards Everywhere": the same as the checkbox in Settings, General, "Keys cards"
///   (Views/KeysCardsEverywhere.swift). Return turns the welcome's and Today's cards and their "?" caps
///   all on, or all off when they're all on already. The box stays open so you can see it change.
///
/// The cards are only lists of keys: they change nothing and store nothing. The lock, the password, the
/// face check, the tokens, the alerts and the phone check are untouched, nothing is sent anywhere, and
/// the rows aren't offered while Tap In is Away (the search box refuses then anyway).
///
/// Off at first. Mac-only setting in UserDefaults: palette.keysCards (Settings, Search,
/// "Keys cards from the search box").
@MainActor
enum KeysCardsPalette {
    nonisolated static let key = "palette.keysCards"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// The four switches "Keys cards everywhere" ticks together.
    private static let everywhereKeys = [
        WelcomeKeysCard.key, WelcomeKeysCardButtonSetting.key,
        TodayKeysCard.key, TodayKeysCardButtonSetting.key
    ]

    private static func flag(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? false
    }

    private static let words = "keys key keyboard card cards shortcut shortcuts cheat sheet help question mark ?"

    /// Both rows, when it's switched on and Tap In isn't Away.
    static func paletteCommands() -> [PaletteCommand] {
        guard isOn, TapIn.shared.state != .away else { return [] }
        return [showRow(), everywhereRow()]
    }

    // MARK: Show the card for this screen

    private static func showRow() -> PaletteCommand {
        let onWelcome = WelcomeWindow.shared.isShowing
        let cardOn = onWelcome ? WelcomeKeysCard.isOn : TodayKeysCard.isOn
        let subtitle: String
        if onWelcome {
            subtitle = cardOn ? "The welcome's keys, right now"
                              : "The welcome's card is off: Return switches it on and shows it"
        } else {
            let here = Router.shared.pane == .today
            let start = here ? "Today's keys, right now" : "Goes to Today and shows its keys"
            subtitle = cardOn ? start : start + " (switches Today's card on, it's off now)"
        }
        return PaletteCommand(id: "keys.show", title: "Show the Keys Card", subtitle: subtitle,
                              symbol: "keyboard", group: "Actions",
                              keywords: words + (onWelcome ? " welcome" : " today"),
                              accessory: "Keys", verb: "Show") {
            // Let the box close first, so the card isn't hidden behind it.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard TapIn.shared.state != .away else { return }
                if onWelcome {
                    guard WelcomeWindow.shared.isShowing else { return }
                    if !WelcomeKeysCard.isOn { UserDefaults.standard.set(true, forKey: WelcomeKeysCard.key) }
                    WelcomeKeysCard.shared.open()
                } else {
                    if !TodayKeysCard.isOn { UserDefaults.standard.set(true, forKey: TodayKeysCard.key) }
                    if Router.shared.pane != .today {
                        Router.shared.pane = .today
                        TapIn.openMainWindow()
                        // Give the Today screen a moment to appear before the card does.
                        try? await Task.sleep(nanoseconds: 350_000_000)
                    }
                    TodayKeysCard.shared.open()
                }
            }
        }
    }

    // MARK: Keys cards everywhere on or off

    private static func everywhereRow() -> PaletteCommand {
        let states = everywhereKeys.map(flag)
        let allOn = !states.contains(false)
        let noneOn = !states.contains(true)
        let subtitle: String
        if allOn {
            subtitle = "On: the welcome's and Today's cards with their \u{201C}?\u{201D} caps. Return turns them off"
        } else if noneOn {
            subtitle = "Off. Return turns on the welcome's and Today's cards with their \u{201C}?\u{201D} caps"
        } else {
            subtitle = "Some are on. Return turns on the rest"
        }
        return PaletteCommand(id: "keys.everywhere", title: "Keys Cards Everywhere", subtitle: subtitle,
                              symbol: allOn ? "keyboard.fill" : "keyboard", group: "Actions",
                              keywords: words + " everywhere all on off switch toggle settings welcome today",
                              accessory: "Keys", verb: allOn ? "Turn Off" : "Turn On", keepsOpen: true) {
            // Same as the checkbox: all on, or all off when every one is on already.
            let turnOn = everywhereKeys.contains { !flag($0) }
            for key in everywhereKeys { UserDefaults.standard.set(turnOn, forKey: key) }
            // A card that's open when they go off closes with them.
            if !turnOn {
                WelcomeKeysCard.shared.close()
                TodayKeysCard.shared.close()
            }
            LauncherHUD.show(turnOn ? "Keys cards on" : "Keys cards off", symbol: "keyboard")
        }
    }
}

// MARK: - Settings

/// The switch, in Settings, Search, "Keys cards from the search box".
struct KeysCardsPaletteSettings: View {
    @AppStorage(KeysCardsPalette.key) private var isOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Type \u{201C}keys\u{201D} for the Keys cards", isOn: $isOn)
                .help("Two rows: \u{201C}Show the Keys Card\u{201D} for the screen you're on (the welcome's while it's up, otherwise Today's), and \u{201C}Keys Cards Everywhere\u{201D} to turn all the Keys cards and their \u{201C}?\u{201D} caps on or off.")
            if isOn {
                Text("\u{201C}Show the Keys Card\u{201D} switches that screen's card on if it's off. \u{201C}Keys Cards Everywhere\u{201D} is the same as the checkbox in Settings, General, \u{201C}Keys cards\u{201D}. Never while Away.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
    }
}

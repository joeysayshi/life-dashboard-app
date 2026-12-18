import SwiftUI

// MARK: - The search box lines on the welcome's Keys card

/// Lines on the welcome's Keys card for the search box's ways in (daily feature, 12 Dec; the top idea on
/// the list that this task can reach). The search box can already open this card: ⌘↩ "Show Its Keys
/// Card" on the "Show the welcome screen" row (Services/Launcher/KeysCardsScreenAction.swift), and typing
/// "keys" for "Show the Keys Card" while the welcome is up (Services/Launcher/KeysCardsPalette.swift).
/// Those are easy to miss, so when this is on the card lists them, just above its own "?" row, but only
/// while that way in is switched on in Settings, Search. It's the welcome's twin of Today's lines
/// (Views/Today/TodayKeysCardPaletteLine.swift).
///
/// On the welcome the search box comes up with the "search from anywhere" shortcut (⌥Space unless Joey
/// changed it, Services/GlobalSearch.swift), not ⌘K, so the lines show that shortcut. When that shortcut
/// is switched off there's no way to open the box over the welcome, so there's nothing to list.
///
/// It's only text on the card: it reads the search box switches and changes none of them. Nothing is
/// stored or sent. The lock, the password, the face check, the tokens, the alerts and the phone check
/// are untouched.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.keysCard.paletteLine (the checkbox on
/// the Tap In screen, "Customise the welcome screen", "Under the greeting", under the Keys card's).
@MainActor
enum WelcomeKeysCardPaletteLine {
    nonisolated static let key = "tapIn.welcome.keysCard.paletteLine"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// The lines to show on the card right now: the keys, and what they do. Empty when switched off,
    /// when the search-from-anywhere shortcut is off, or when neither way in from the search box is on.
    static var lines: [(keys: [String], text: String)] {
        guard isOn, GlobalSearch.shared.isOn else { return [] }
        let open = GlobalSearch.shared.hotKey.display
        var lines: [(keys: [String], text: String)] = []
        let defaults = UserDefaults.standard
        if defaults.object(forKey: KeysCardsScreenAction.key) as? Bool ?? false {
            lines.append(([open, "\u{2318}\u{21A9}"],
                          "From any app, pick \u{201C}Show the welcome screen\u{201D} and press \u{2318}\u{21A9} to bring the welcome back with this card open"))
        }
        if defaults.object(forKey: KeysCardsPalette.key) as? Bool ?? false {
            lines.append(([open],
                          "Type \u{201C}keys\u{201D} for \u{201C}Show the Keys Card\u{201D} while the welcome is up"))
        }
        return lines
    }
}

// MARK: - Settings

/// The checkbox under the Keys card's on the Tap In screen, "Customise the welcome screen" (TapIn/WelcomeLayout.swift).
struct WelcomeKeysCardPaletteLineSettings: View {
    @AppStorage(WelcomeKeysCard.key) private var cardOn = false
    @AppStorage(WelcomeKeysCardPaletteLine.key) private var isOn = false
    @AppStorage(KeysCardsScreenAction.key) private var screenAction = false
    @AppStorage(KeysCardsPalette.key) private var typeKeys = false
    @ObservedObject private var search = GlobalSearch.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("List the search box's ways to open that card (\(search.hotKey.display), \u{2318}\u{21A9}) on it", isOn: $isOn)
                .toggleStyle(.checkbox)
                .disabled(!cardOn)
                .help(cardOn
                      ? "Adds a line to the welcome's Keys card for \u{2318}\u{21A9} \u{201C}Show Its Keys Card\u{201D} on \u{201C}Show the welcome screen\u{201D} in the search box (and for typing \u{201C}keys\u{201D}), while those are switched on in Settings, Search. Only text on the card."
                      : "Switch on the Keys card above first.")
            if cardOn, isOn {
                if !search.isOn {
                    note("Nothing to list: the search-from-anywhere shortcut is off (Settings, General), so the search box can't open over the welcome.")
                } else if !screenAction, !typeKeys {
                    note("Nothing to list yet: switch on \u{201C}\u{2318}\u{21A9} on the Today and welcome rows\u{201D} or \u{201C}Type \u{201C}keys\u{201D}\u{201D} in Settings, Search.")
                }
            }
        }
        .padding(.leading, 20)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 20)
    }
}

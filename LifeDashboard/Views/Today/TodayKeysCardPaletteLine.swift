import SwiftUI

// MARK: - The ⌘K lines on Today's Keys card

/// A line on Today's Keys card for the search box's way in (daily feature, 12 Dec; the top idea on the
/// list that this task can reach). The ⌘K box can already open this card: ⌘↩ "Show Its Keys Card" on
/// the "Today" row (Services/Launcher/KeysCardsScreenAction.swift), and typing "keys" for "Show the Keys
/// Card" (Services/Launcher/KeysCardsPalette.swift). Those are easy to miss, so when this is on the card
/// lists them, right under its own ⌘K row, but only while that way in is switched on in Settings, Search.
///
/// It's only text on the card: it reads the two search box switches and changes neither. Nothing is
/// stored or sent. Tap In is untouched.
///
/// Off at first. Mac-only setting in UserDefaults: today.keysCard.paletteLine (Settings, General,
/// "Habits", under the "?" beside the date).
enum TodayKeysCardPaletteLine {
    static let key = "today.keysCard.paletteLine"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// The lines to show on the card right now: the keys, and what they do. Empty when switched off,
    /// or when neither way in from the search box is on.
    static var lines: [(keys: [String], text: String)] {
        guard isOn else { return [] }
        var lines: [(keys: [String], text: String)] = []
        let defaults = UserDefaults.standard
        if defaults.object(forKey: KeysCardsScreenAction.key) as? Bool ?? false {
            lines.append((["\u{2318}K", "\u{2318}\u{21A9}"],
                          "In the search box, pick \u{201C}Today\u{201D} and press \u{2318}\u{21A9} to come back here with this card open"))
        }
        if defaults.object(forKey: KeysCardsPalette.key) as? Bool ?? false {
            lines.append((["\u{2318}K"],
                          "Type \u{201C}keys\u{201D} for \u{201C}Show the Keys Card\u{201D} from anywhere in the app"))
        }
        return lines
    }
}

// MARK: - Settings

/// The checkbox in Settings, General, "Habits", under the "?" beside the date.
struct TodayKeysCardPaletteLineSettings: View {
    @AppStorage(TodayKeysCard.key) private var cardOn = false
    @AppStorage(TodayKeysCardPaletteLine.key) private var isOn = false
    @AppStorage(KeysCardsScreenAction.key) private var screenAction = false
    @AppStorage(KeysCardsPalette.key) private var typeKeys = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("List the search box's ways to open it (\u{2318}K, \u{2318}\u{21A9}) on the card", isOn: $isOn)
                .disabled(!cardOn)
                .help(cardOn
                      ? "Adds a line to Today's Keys card for \u{2318}\u{21A9} \u{201C}Show Its Keys Card\u{201D} on the Today row in \u{2318}K (and for typing \u{201C}keys\u{201D}), while those are switched on in Settings, Search."
                      : "Switch on the Keys card above first.")
            if cardOn, isOn, !screenAction, !typeKeys {
                Text("Nothing to list yet: switch on \u{201C}\u{2318}\u{21A9} on the Today and welcome rows\u{201D} or \u{201C}Type \u{201C}keys\u{201D}\u{201D} in Settings, Search.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
        .padding(.leading, 20)
    }
}

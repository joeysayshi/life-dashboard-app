import SwiftUI

// MARK: - A "?" key cap in the welcome's corner

/// A tiny "?" key cap in the top-right corner of the welcome (daily feature, 12 Dec; the top idea on
/// the list). It shows only while the welcome's "Keys" card is switched on (TapIn/WelcomeKeysCard.swift),
/// so the card can be opened with the mouse as well as with ?. A click opens the card; a click anywhere,
/// ? or Esc closes it, as before. It's the same idea as the "?" beside the date on Today
/// (Views/Today/TodayKeysCardButton.swift).
///
/// It's only a button: it opens the same card and changes nothing else. The lock, the password, the
/// face check, the tokens, the alerts and the phone check are untouched, and nothing is stored or sent.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.keysCard.button (the checkbox on the
/// Tap In screen, "Customise the welcome screen", "Under the greeting", under "Press ? for a card …").
enum WelcomeKeysCardButtonSetting {
    static let key = "tapIn.welcome.keysCard.button"
}

struct WelcomeKeysCardButton: View {
    @AppStorage(WelcomeKeysCard.key) private var cardOn = false
    @AppStorage(WelcomeKeysCardButtonSetting.key) private var isOn = false
    @ObservedObject private var card = WelcomeKeysCard.shared
    @ObservedObject private var tapIn = TapIn.shared
    @State private var hovering = false

    var body: some View {
        // Only at home (the card itself only opens then) and not while the card is already up.
        if cardOn, isOn, tapIn.state == .home, !card.isOpen {
            Button {
                WelcomeKeysCard.shared.open()
            } label: {
                Text("?")
                    .font(.callout.monospaced().weight(.semibold))
                    .frame(minWidth: 12)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(hovering ? Theme.accent.opacity(0.18) : Color.primary.opacity(0.08))
                    )
                    .foregroundStyle(hovering ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .onHover { hovering = $0 }
            .help("Keys the welcome answers to (or press ?)")
            .accessibilityLabel("Show the keys the welcome answers to")
            .transition(.opacity)
        }
    }
}

// MARK: - Settings

/// The checkbox under "Press ? for a card of the keys …" (TapIn/WelcomeLayout.swift).
struct WelcomeKeysCardButtonSettings: View {
    @AppStorage(WelcomeKeysCard.key) private var cardOn = false
    @AppStorage(WelcomeKeysCardButtonSetting.key) private var isOn = false

    var body: some View {
        Toggle("A small \u{201C}?\u{201D} in the welcome's corner, to open that card with a click", isOn: $isOn)
            .toggleStyle(.checkbox)
            .disabled(!cardOn)
            .padding(.leading, 20)
            .help(cardOn
                  ? "Shows a tiny \u{201C}?\u{201D} key cap in the top-right corner of the welcome. Click it for the same Keys card that ? opens."
                  : "Switch on the Keys card above first.")
    }
}

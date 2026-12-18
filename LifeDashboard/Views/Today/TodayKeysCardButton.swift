import SwiftUI

// MARK: - A "?" key cap in the Today header

/// A tiny "?" key cap beside the date in the Today screen's header (daily feature, 12 Dec; the top
/// idea on the list). It shows only while the Today "Keys" card is switched on
/// (Views/Today/TodayKeysCard.swift), so the card can be opened with the mouse as well as with ?.
/// A click opens the card; a click anywhere (or ?, or Esc) closes it, as before.
///
/// It's only a button: it opens the same card and changes nothing else. Nothing is stored or sent.
/// Tap In is untouched.
///
/// Off at first. Mac-only setting in UserDefaults: today.keysCard.button (Settings, General,
/// "Habits", under the Keys card checkbox).
enum TodayKeysCardButtonSetting {
    static let key = "today.keysCard.button"
}

struct TodayKeysCardButton: View {
    @AppStorage(TodayKeysCard.key) private var cardOn = false
    @AppStorage(TodayKeysCardButtonSetting.key) private var isOn = false
    @State private var hovering = false

    var body: some View {
        if cardOn, isOn {
            Button {
                TodayKeysCard.shared.open()
            } label: {
                Text("?")
                    .font(.caption.monospaced().weight(.semibold))
                    .frame(minWidth: 10)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(hovering ? Theme.accent.opacity(0.18) : Color.primary.opacity(0.08))
                    )
                    .foregroundStyle(hovering ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .onHover { hovering = $0 }
            .help("Keys that work on Today (or press ?)")
            .accessibilityLabel("Show the keys that work on the Today screen")
        }
    }
}

// MARK: - Settings

/// The checkbox under "Press ? on the Today screen …" in Settings, General, "Habits".
struct TodayKeysCardButtonSettings: View {
    @AppStorage(TodayKeysCard.key) private var cardOn = false
    @AppStorage(TodayKeysCardButtonSetting.key) private var isOn = false

    var body: some View {
        Toggle("A small \u{201C}?\u{201D} beside the date on Today, to open that card with a click", isOn: $isOn)
            .disabled(!cardOn)
            .padding(.leading, 20)
            .help(cardOn
                  ? "Shows a tiny \u{201C}?\u{201D} key cap beside the date at the top of the Today screen. Click it for the same Keys card that ? opens."
                  : "Switch on the Keys card above first.")
    }
}

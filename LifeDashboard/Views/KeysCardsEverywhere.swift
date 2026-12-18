import SwiftUI

// MARK: - One switch for both Keys cards

/// "Keys cards everywhere" (daily feature, 12 Dec; the top idea on the list that this task can reach).
/// Two screens now have a "Keys" card, each with its own little "?" key cap to open it with a click,
/// and their four checkboxes live in two different places:
///   - the welcome's card and its "?" in the corner (TapIn/WelcomeKeysCard.swift and
///     TapIn/WelcomeKeysCardButton.swift), on the Tap In screen, "Customise the welcome screen",
///     "Under the greeting";
///   - Today's card and its "?" beside the date (Views/Today/TodayKeysCard.swift and
///     Views/Today/TodayKeysCardButton.swift), in Settings, General, "Habits".
/// This one checkbox ticks (or unticks) all four in one go.
///
/// It keeps no setting of its own: it just reads and writes those four, so the separate checkboxes
/// still work for picking and choosing. When only some are on it shows the "–" (mixed) mark, and
/// clicking it then turns them all on. A small grey line underneath says which are on.
///
/// The cards are only lists of keys: they change nothing and store nothing. The lock, the password,
/// the face check, the tokens, the alerts and the phone check are untouched, and nothing is sent
/// anywhere. Off at first (because all four are off at first). It sits in Settings, General, in its
/// own "Keys cards" section right above "Habits".
struct KeysCardsEverywhereSettings: View {
    // The welcome's card and its "?" cap.
    @AppStorage(WelcomeKeysCard.key) private var welcomeCard = false
    @AppStorage(WelcomeKeysCardButtonSetting.key) private var welcomeButton = false
    // Today's card and its "?" cap.
    @AppStorage(TodayKeysCard.key) private var todayCard = false
    @AppStorage(TodayKeysCardButtonSetting.key) private var todayButton = false

    /// What's on right now, in plain words, for the grey line.
    private var summary: String? {
        let all = [welcomeCard, welcomeButton, todayCard, todayButton]
        if !all.contains(true) { return nil }
        if !all.contains(false) { return "Press ? or click the \u{201C}?\u{201D} on the welcome and on Today." }
        var on: [String] = []
        if welcomeCard { on.append(welcomeButton ? "the welcome's card and its \u{201C}?\u{201D}" : "the welcome's card") }
        if todayCard { on.append(todayButton ? "Today's card and its \u{201C}?\u{201D}" : "Today's card") }
        let list = on.isEmpty ? "only a \u{201C}?\u{201D} without its card" : on.joined(separator: " and ")
        return "On now: \(list). Tick this to switch on the rest."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Toggle(sources:) shows ticked when all are on, "–" when some are, and sets them all together.
            Toggle(sources: [$welcomeCard, $welcomeButton, $todayCard, $todayButton], isOn: \.self) {
                Label("Keys cards everywhere (the welcome's and Today's, with their \u{201C}?\u{201D} caps)", systemImage: "keyboard")
            }
            .toggleStyle(.checkbox)
            .help("Ticks four checkboxes together: the welcome's Keys card and the \u{201C}?\u{201D} in its corner (Tap In screen, Customise the welcome screen), and Today's Keys card and the \u{201C}?\u{201D} beside its date (Habits, below). Untick it to turn them all off. The separate checkboxes still work on their own. Only lists of keys; nothing else changes.")
            if let summary {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 28)
            }
        }
    }
}

import SwiftUI
import AppKit

// MARK: - The "Keys" card on the welcome

/// A "Keys" cheat sheet on the welcome (daily feature, 7 Dec; Joey's top idea on the list).
/// Press ? (outside a typing box) and a small card lists every key the welcome answers to right now,
/// only the ones that are switched on and would actually do something this time: 1 to 8 for the
/// launchpad, Space for a bigger look at a photo, Shift-M / Shift-N and Z for the photos, Return,
/// "n" for Goodnight, "/" for Quick capture, "?" and Esc.
///
/// "?" used to go straight to the Ask Joey box. With this on, the first "?" shows the card and a
/// second "?" closes it and goes on to Ask Joey, so nothing is lost. Esc or a click closes the card;
/// any other key closes it and then does its usual job (so 3 still opens the third app).
///
/// It's only a list: it reads the same switches the keys do and changes none of them. The lock, the
/// password, the face check, the tokens, the alerts and the phone check are untouched, and nothing is
/// stored or sent. Whether the card is open is memory only and is forgotten when the welcome closes.
///
/// Off at first. Mac-only setting in UserDefaults: tapIn.welcome.keysCard (the checkbox on the Tap In
/// screen, "Customise the welcome screen", "Under the greeting", under "Use the keyboard on the welcome").
@MainActor
final class WelcomeKeysCard: ObservableObject {
    static let shared = WelcomeKeysCard()

    nonisolated static let key = "tapIn.welcome.keysCard"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    /// Whether the card is showing. Memory only.
    @Published private(set) var isOpen = false

    private init() {}

    /// Opens the card from the "?" key cap in the welcome's corner (TapIn/WelcomeKeysCardButton.swift).
    /// Same rules as pressing ?: only when the card is switched on, at home, and not over a big photo.
    func open() {
        guard Self.isOn, TapIn.shared.state == .home, !isOpen, !WelcomeBigLook.shared.isOpen else { return }
        withAnimation(.easeOut(duration: 0.18)) { isOpen = true }
    }

    func close() {
        guard isOpen else { return }
        withAnimation(.easeOut(duration: 0.15)) { isOpen = false }
    }

    /// The welcome went away: the card goes with it, without an animation.
    func forget() {
        isOpen = false
    }

    // MARK: Keys

    /// Called first by the welcome window's own key handler (TapIn/TapInWindows.swift), before the
    /// bigger look. Returns true when the key was used here; otherwise the welcome handles it as before.
    func handle(_ event: NSEvent) -> Bool {
        guard Self.isOn, TapIn.shared.state == .home else {
            forget()
            return false
        }
        // With ⌘, ⌥ or ⌃ held the key isn't for the welcome (Shift is fine: "?" needs it).
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let question = event.characters == "?"

        if isOpen {
            close()
            // Esc: just the card. The welcome stays.
            if event.keyCode == 53 { return true }
            if question {
                // A second "?" goes on to the Ask Joey box, as "?" did before (TapIn/WelcomeAsk.swift).
                if WelcomeLayout.shared.shows(.ask) {
                    NotificationCenter.default.post(name: .welcomeFocusAsk, object: nil)
                }
                return true
            }
            // Any other key closes the card and then does its usual job.
            return false
        }

        // While a photo is open big, its own keys come first (TapIn/WelcomeBigLook.swift).
        guard question, !event.isARepeat, !WelcomeBigLook.shared.isOpen else { return false }
        withAnimation(.easeOut(duration: 0.18)) { isOpen = true }
        return true
    }
}

// MARK: - Over the welcome

/// Sits on top of the whole welcome (TapIn/WelcomeView.swift); shows nothing unless the card is open.
struct WelcomeKeysCardOverlay: View {
    /// The photos the welcome's Seen row is showing (empty when nobody was seen).
    let seen: [TapIn.Sighting]

    @ObservedObject private var card = WelcomeKeysCard.shared
    @ObservedObject private var layout = WelcomeLayout.shared
    @ObservedObject private var tapIn = TapIn.shared
    @ObservedObject private var answers = SeenPhotoAnswers.shared
    @ObservedObject private var look = WelcomeBigLook.shared
    @ObservedObject private var missedKeys = WelcomeMissedYesterdayKeys.shared

    private struct Row: Identifiable {
        let keys: [String]
        let text: String
        var id: String { text }
    }

    var body: some View {
        if card.isOpen {
            ZStack {
                // A click anywhere around the card closes it (the welcome stays).
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { card.close() }

                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Keys")
                            .font(.display(22))
                        Spacer(minLength: 8)
                        Text("What works on the welcome right now")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(rows) { row in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                HStack(spacing: 4) {
                                    ForEach(row.keys, id: \.self) { key in
                                        WelcomeSeenMarkAllKeyCap(key: key)
                                    }
                                }
                                .frame(width: 96, alignment: .leading)
                                Text(row.text)
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    Text("Any other key closes this card and does its usual job. Which keys work is set on the Tap In screen, \u{201C}Customise the welcome screen\u{201D}.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(24)
                .frame(width: 480, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: Theme.corner + 4, style: .continuous)
                        .fill(Theme.window)
                        .shadow(color: .black.opacity(0.3), radius: 24, y: 8)
                )
                .contentShape(Rectangle())
                .onTapGesture { card.close() }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
        }
    }

    /// Only the keys that are switched on and would do something now, in the order the welcome asks them.
    private var rows: [Row] {
        var rows: [Row] = []
        let home = tapIn.state == .home
        let olderCount = WelcomeOlderUnchecked.count(tapIn.sightings, leavingOut: seen)
        // The same test the "older photos to check" link and Return use (TapIn/WelcomeQuietReturn.swift).
        let olderShown = UserDefaults.standard.bool(forKey: WelcomeOlderUnchecked.key) && VisitorNotMe.isOn && olderCount > 0

        if layout.shows(.apps) {
            let count = min(8, RecentApps.shared.launchpad.count)
            if count > 0 {
                rows.append(Row(keys: [count == 1 ? "1" : "1\u{2013}\(count)"], text: "Open that app from the launchpad"))
            }
        }
        if home, WelcomeBigLook.isOn || WelcomeOlderBigLook.isOn, !look.photos.isEmpty {
            rows.append(Row(keys: ["Space"], text: "Open a photo bigger, then \u{2190} \u{2192} to step, M \u{201C}It was me\u{201D}, N \u{201C}Not me\u{201D}, Esc to make it small"))
        }
        if home, WelcomeMarkOlderKeys.isOn, olderCount > 0 {
            rows.append(Row(keys: ["\u{21E7}M", "\u{21E7}N", "Z"], text: "Every older photo \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}; Z undoes"))
        } else if home, WelcomeSeenMarkAllKeys.isOn, !seen.isEmpty {
            rows.append(Row(keys: ["\u{21E7}M", "\u{21E7}N", "Z"], text: "Every photo from this time away \u{201C}Me\u{201D} or \u{201C}Not me\u{201D}; Z undoes"))
        }
        if home {
            if !seen.isEmpty, WelcomeSeenDoneKey.isOn {
                rows.append(Row(keys: ["\u{21A9}"], text: WelcomeSeenCloseKey.isOn
                    ? "Once every photo has an answer, put them away; Return again closes the welcome"
                    : "Once every photo has an answer, put them away"))
            } else if seen.isEmpty, !olderShown, WelcomeQuietReturn.isOn {
                rows.append(Row(keys: ["\u{21A9}"], text: "Close the welcome (nothing to check)"))
            }
        }
        // Shift-number for "I did it" on Missed yesterday (TapIn/WelcomeMissedYesterdayKeys.swift).
        if home, WelcomeMissedYesterdayKeys.isOn {
            let numbers = missedKeys.listedNumbers
            if let first = numbers.first, let last = numbers.last {
                rows.append(Row(keys: [first == last ? "\u{21E7}\(first)" : "\u{21E7}\(first)\u{2013}\(last)"],
                                text: "\u{201C}I did it\u{201D} for a habit missed yesterday"))
            }
        }
        // Shift-T for "Tick it" in the brief's usual skip day nudge (TapIn/MorningBriefSkipDayKey.swift).
        if home, MorningBriefSkipDayKey.isOn, let first = MorningBriefSkipDayKey.shared.listed().first {
            rows.append(Row(keys: ["\u{21E7}T"], text: "Tick \(first.habit.name) for today (usual skip day)"))
        }
        // Shift-X to hide that nudge until tomorrow (TapIn/MorningBriefSkipDayHideKey.swift).
        if home, MorningBriefSkipDayHideKey.isOn, let first = MorningBriefSkipDayKey.shared.listed().first {
            rows.append(Row(keys: ["\u{21E7}X"], text: "Hide the skip day nudge for \(first.habit.name) until tomorrow"))
        }
        if WelcomeGoodnight.isShowing {
            rows.append(Row(keys: ["n"], text: "Say goodnight"))
        }
        if layout.shows(.capture) {
            rows.append(Row(keys: ["/"], text: "Type in Quick capture"))
        }
        // The search box's ways back to this card, while switched on (TapIn/WelcomeKeysCardPaletteLine.swift).
        for line in WelcomeKeysCardPaletteLine.lines {
            rows.append(Row(keys: line.keys, text: line.text))
        }
        rows.append(Row(keys: ["?"], text: layout.shows(.ask) ? "Again: ask Joey a question" : "Again: close this card"))
        rows.append(Row(keys: ["Esc"], text: "Close this card; again to go to your desktop"))
        return rows
    }
}

// MARK: - Settings

/// The checkbox under "Use the keyboard on the welcome" (TapIn/WelcomeLayout.swift).
struct WelcomeKeysCardSettings: View {
    @AppStorage(WelcomeKeysCard.key) private var isOn = false

    var body: some View {
        Toggle("Press ? for a card of the keys the welcome answers to right now", isOn: $isOn)
            .toggleStyle(.checkbox)
            .help("On the welcome, ? (outside a typing box) shows a small card listing only the keys that are switched on and would do something right now. Press ? again to go on to Ask Joey; Esc, a click or any other key closes the card. Only a list; nothing is changed or stored.")
    }
}

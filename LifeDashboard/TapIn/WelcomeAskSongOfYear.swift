import SwiftUI

// MARK: - "Song of 2026?" on the welcome screen's Ask Joey

/// "Song of 2026?" (28 Nov): around New Year, the welcome screen's Ask Joey shows a starter chip
/// that asks Joey "what was my song of 2026?", so the question is one click after tapping in. Joey
/// answers through his focus_music tool, action yearly (Services/FocusMusicYearlyJoey.swift), with
/// the year's most replayed focus song and the runner-up, and then "play it" or "save it" work as
/// usual in the same little thread.
///
/// When it shows: the same New Year window as the "Your song of 2026" card under Today's habits
/// (TapIn/WelcomeSongOfYear.swift): from 20 Dec to 31 Dec it asks about this year ("…so far" until
/// the 31st), and from 1 Jan to 14 Jan about the year that just ended. Only when there is a song
/// (one that played twice or more in that year's focus blocks), so the chip never leads to "no
/// song yet". The chip is in the colour of the area the song played in most, like the card.
/// Right-click for "Your year" (opens the Review screen) or "Not this year" (hides it until next
/// New Year).
/// Needs "Joey can answer “what was my song of the year?”" (Review screen, "Your year" card
/// settings) and "Remember what played in each block" (Focus screen), so it never switches anything
/// on by itself. It doesn't follow the welcome card's own switches, so it still shows when the card
/// is hidden with ×.
/// Mac-only settings in UserDefaults: welcome.askSongOfYear (the chip, on; switch in "Customise the
/// welcome screen", Ask Joey) and welcome.askSongOfYearClosed (the year hidden with "Not this
/// year"). Nothing new is stored or goes online; Tap In untouched.
@MainActor
enum WelcomeAskSongOfYear {
    static let starterKey = "welcome.askSongOfYear"
    static let closedKey = "welcome.askSongOfYearClosed"

    /// What the chip shows and asks.
    struct Starter {
        var year: Int
        /// The chip's words: "Song of 2026?"
        var text: String
        /// What it asks Joey: "What's my song of 2026 so far?"
        var question: String
        var help: String
        var color: Color
    }

    static var starterOn: Bool { UserDefaults.standard.object(forKey: starterKey) as? Bool ?? true }

    /// The year to ask about today: the New Year window only (not the card's "any time of year").
    static func year(now: Date = Date()) -> Int? {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: now)
        guard let y = parts.year, let m = parts.month, let d = parts.day else { return nil }
        if m == 12 && d >= WelcomeSongOfYear.fromDecember { return y }
        if m == 1 && d <= WelcomeSongOfYear.untilJanuary { return y - 1 }
        return nil
    }

    /// The chip, or nil when nothing should show.
    static func starter(now: Date = Date()) -> Starter? {
        guard starterOn, FocusMusicYearlyJoey.isOn, FocusMusicPlayed.shared.isOn,
              let y = year(now: now),
              UserDefaults.standard.string(forKey: closedKey) != String(y),
              let start = Calendar.current.date(from: DateComponents(year: y, month: 1, day: 1)) else { return nil }
        let end = YearlyOnRepeat.end(of: start)
        // Counted the same way as Joey's answer and the "Your year" tile.
        guard let top = YearlyOnRepeat.top(from: start, to: end) else { return nil }
        let parts = Calendar.current.dateComponents([.month, .day], from: now)
        let soFar = now < end && !(parts.month == 12 && parts.day == 31)
        let name = String(y)
        let question = soFar ? "What's my song of \(name) so far?" : "What was my song of \(name)?"
        let help = "Joey names your most replayed focus song of \(name)" + (soFar ? " so far" : "")
            + " and the runner-up, then \u{201C}play it\u{201D} or \u{201C}save it\u{201D}. Right-click for more."
        return Starter(year: y, text: "Song of \(name)?", question: question, help: help,
                       color: top.area?.color ?? Theme.accent)
    }

    /// Hides the chip until next New Year.
    static func close(_ year: Int) {
        UserDefaults.standard.set(String(year), forKey: closedKey)
    }
}

/// The switch inside WelcomeAskSettings.
struct WelcomeAskSongOfYearSettings: View {
    @AppStorage(WelcomeAskSongOfYear.starterKey) private var on = true
    @AppStorage(WelcomeAskSongOfYear.closedKey) private var closed = ""
    let enabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $on) {
                Label("\u{201C}Song of 2026?\u{201D} from 20 Dec to 14 Jan", systemImage: "star")
            }
            .disabled(!enabled)
            .help("Adds a chip that asks Joey for the year's most replayed focus song, around New Year, once a song has played twice or more. Needs \u{201C}Joey can answer \u{201C}what was my song of the year?\u{201D}\u{201D} on the Review screen's \u{201C}Your year\u{201D} card and \u{201C}Remember what played in each block\u{201D} on the Focus screen.")
            if !closed.isEmpty {
                HStack(spacing: 8) {
                    Text("Hidden for \(closed).")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Show it again") { closed = "" }
                        .buttonStyle(.borderless)
                        .font(.callout)
                }
                .padding(.leading, 28)
            }
        }
    }
}

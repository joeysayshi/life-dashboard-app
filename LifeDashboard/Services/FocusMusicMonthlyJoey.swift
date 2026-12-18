import SwiftUI

// MARK: - Ask Joey "what were my top songs each week this month?"

/// Ask Joey "what were my top songs each week this month?" (28 Nov): Joey reads the same
/// week-by-week list as "Copy weeks as list" on the "On repeat" tile of the Review screen's
/// "Your month" card (Views/MonthlyOnRepeat.swift), typed or out loud: each week's most replayed
/// focus song ("Week of 2 Nov: Holocene by Bon Iver, 9 plays"), one per week, numbered. The weeks
/// are the month's Monday-to-Sunday weeks whose Sunday falls in it, each counted exactly like the
/// "Your week" tile (twice or more), so the numbers match the card.
///
/// Then "copy that" puts the list on the clipboard in the tile's exact words (heading and one line
/// per week; "with Spotify links" adds each song's link), "play the second one" plays that week's
/// song in Spotify, and "save the first one" / "save them all" puts it in "Songs that kept you going"
/// for the area it played in most. "…last month?" works too (up to 11 months back, as far as the
/// remembered blocks go).
///
/// Joey's focus_music tool, actions monthly_weeks, copy_monthly_weeks, play_monthly_weeks and
/// save_monthly_weeks, routed first in AssistantTools. It only reads what "Remember what played in
/// each block" already wrote down (Services/FocusMusicPlayed.swift), so it follows that switch;
/// saving follows the heart switch on "Songs that kept you going". Switch: Review screen, "Your
/// month" card settings, under "Show the month's most replayed focus song": "Joey can answer “what
/// were my top songs each week this month?”" (UserDefaults monthlyAsk.weeksList, on). Copying only
/// uses this Mac's clipboard; nothing new is stored or goes online; Tap In untouched.
@MainActor
enum FocusMusicMonthlyJoey {
    static let key = "monthlyAsk.weeksList"
    /// The focus_music actions this answers.
    static let actions: Set<String> = ["monthly_weeks", "copy_monthly_weeks", "play_monthly_weeks", "save_monthly_weeks"]
    /// How many months back it can go.
    static let furthestMonth = 11

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// The month as the "Your month" card sees it (only its start and "is this month" are used).
    private static func monthSummary(_ back: Int) -> MonthSummary {
        let start = MonthlyReview.monthStart(monthsBack: back)
        let days = (0..<MonthlyReview.length(of: start)).map { Day.adding($0, to: start) }
        let today = Day.start()
        var month = MonthSummary(start: start, days: days, counted: days.filter { $0 <= today }.count)
        month.isCurrent = Day.isSameDay(start, MonthlyReview.monthStart())
        return month
    }

    /// Each started week of the month with a song that played twice or more, counted exactly like
    /// the "Your week" tile (WeeklyOnRepeat), whatever the tiles' own switches say.
    private static func weekTops(_ month: MonthSummary) -> [MonthlyOnRepeat.WeekTop] {
        MonthlyAreaGoals.weekStarts(of: month.start).compactMap { start in
            let week = MonthlyAreaGoals.week(start)
            let blocks = WeeklyOnRepeat.blocks(week)
            guard !blocks.isEmpty else { return nil }
            // "now" inside the week, so FocusMusicWeekly's own start-of-week check keeps every block.
            let entries = FocusMusicWeekly.entries(blocks, now: start.addingTimeInterval(6 * 3600))
            guard let top = entries.first(where: { $0.plays >= FocusMusicWeekly.fewestPlays }) else { return nil }
            return MonthlyOnRepeat.WeekTop(start: start, entry: top)
        }
    }

    /// "this month", "last month", "in September" (with the year when it isn't this year).
    private static func whenText(_ month: MonthSummary, back: Int) -> String {
        if month.isCurrent { return "this month" }
        if back == 1 { return "last month" }
        return MonthlyOnRepeat.shareWhen(month)
    }

    // MARK: Joey's focus_music tool

    /// Joey's answer, or nil for the other focus_music actions.
    static func joey(action: String, number: Int?, month asked: Int?, withLinks: Bool) async -> String? {
        guard actions.contains(action) else { return nil }
        guard isOn else {
            return "Answering about the top song of each week is switched off (Review screen, \u{201C}Your month\u{201D} card settings, \u{201C}Joey can answer \u{2018}what were my top songs each week this month?\u{2019}\u{201D}). Say so in one short sentence."
        }
        let played = FocusMusicPlayed.shared
        guard played.isOn else {
            return "Remembering what played in each block is switched off (Focus screen, \u{201C}Music while focusing\u{201D} panel, \u{201C}Remember what played in each block\u{201D}), so there are no top songs to list. Say so in one short sentence."
        }
        let back = min(max(asked ?? MonthlyReview.shared.defaultMonthsBack, 0), furthestMonth)
        let month = monthSummary(back)
        let found = weekTops(month)
        let when = whenText(month, back: back)
        let cutShort = MonthlyOnRepeat.mayBeCutShort(month)
            ? " Only the last \(FocusMusicPlayed.keepBlocks) blocks with music are remembered, so the start of the month may be missing." : ""

        guard !found.isEmpty else {
            if played.blocks.isEmpty {
                return "No focus block with its own music has been written down yet, so there are no top songs. Once Music while focusing plays for a block, its songs are remembered. Say so briefly."
            }
            return "No week \(when) had a focus song that played twice or more, so there's no week-by-week list.\(cutShort) Say so briefly."
        }
        let saved = FocusMusicSaved.shared

        switch action {
        case "copy_monthly_weeks":
            let text = MonthlyOnRepeat.listText(found, month: month, withHeading: true, withLinks: withLinks)
            MacActions.copyToClipboard(text)
            return "Copied the list of each week's top focus song \(when) (\(found.count) week\(found.count == 1 ? "" : "s")\(withLinks ? ", with Spotify links" : "")) to the clipboard, ready to paste into a message or note. Confirm in a few words."

        case "play_monthly_weeks":
            guard let one = pick(number ?? 1, from: found) else {
                return "The list \(when) has \(found.count) week\(found.count == 1 ? "" : "s"). Ask which week's song to play (1 = the first week)."
            }
            guard await SpotifyService.shared.play(uri: one.entry.trackID) else {
                return "Spotify didn't start \(MonthlyOnRepeat.title(one.entry)). It may not be open or signed in. Say so briefly."
            }
            return "Playing \(MonthlyOnRepeat.title(one.entry)) in Spotify. Confirm in a few words."

        case "save_monthly_weeks":
            guard saved.isOn else {
                return "Saving songs is switched off (Focus screen, \u{201C}Songs that kept you going\u{201D}, the switch at its top right). Say so in one short sentence."
            }
            let picked: [MonthlyOnRepeat.WeekTop]
            if number == 0 {
                // The same song can top two weeks; save it once.
                var seen = Set<String>()
                picked = found.filter { seen.insert($0.entry.trackID).inserted }
            } else if let one = pick(number ?? 1, from: found) {
                picked = [one]
            } else {
                return "The list \(when) only has \(found.count) week\(found.count == 1 ? "" : "s"). Ask which one they meant."
            }
            var added: [String] = []
            var already: [String] = []
            for week in picked {
                let entry = week.entry
                let areaName = FocusMusicSaved.areaName(entry.area)
                // The newest block it played in that week names the saved song (as the tiles' hearts do).
                let blockName = WeeklyOnRepeat.blocks(MonthlyAreaGoals.week(week.start))
                    .sorted { $0.start > $1.start }
                    .first { block in block.songs.contains { $0.trackID == entry.trackID } }?.name ?? ""
                if saved.savePlayed(trackID: entry.trackID, name: entry.name, artist: entry.artist,
                                    area: entry.area, blockName: blockName) {
                    added.append("\(MonthlyOnRepeat.title(entry)) for \(areaName)")
                } else {
                    already.append("\(MonthlyOnRepeat.title(entry)) (\(areaName))")
                }
            }
            var text = ""
            if !added.isEmpty {
                text += "Saved \(added.joined(separator: ", ")) to the songs that kept the user going (Focus screen, \u{201C}Songs that kept you going\u{201D}). "
            }
            if !already.isEmpty {
                text += "\(already.joined(separator: ", ")) \(already.count == 1 ? "was" : "were") already saved. "
            }
            return text + "Confirm in one short sentence."

        default: // monthly_weeks
            let lines = found.enumerated().map { offset, week -> String in
                let entry = week.entry
                var text = "\(offset + 1). Week of " + week.start.formatted(.dateTime.day().month(.wide))
                    + ": \(MonthlyOnRepeat.title(entry)) (\(FocusMusicWeekly.count(entry))"
                if let area = entry.area { text += ", mostly \(area.title)" }
                if saved.isSaved(entry.trackID, area: entry.area) { text += ", already saved" }
                return text + ")"
            }
            let distinct = Set(found.map(\.entry.trackID)).count
            var reply = "The user's most replayed focus song each week \(when) (Monday-to-Sunday weeks, songs that played twice or more), first week first: "
                + lines.joined(separator: "; ") + "."
            if distinct < found.count { reply += " The same song topped more than one week." }
            reply += cutShort
            reply += " Read it as a short list, one week per line (for a spoken answer, one short sentence per week)."
            reply += " Offer to copy it to the clipboard (focus_music copy_monthly_weeks, same month; with_links true adds Spotify links), play a week's song (play_monthly_weeks with number, 1 = the first week)"
            if saved.isOn { reply += " or save one (save_monthly_weeks with number; 0 saves them all, each for the area it played in most)" }
            reply += ". It's the same list as \u{201C}Copy weeks as list\u{201D} on the \u{201C}On repeat\u{201D} tile of the Review screen's \u{201C}Your month\u{201D} card."
            return reply
        }
    }

    /// 1 = the first week in the list, 2 = the second…
    private static func pick(_ number: Int, from weeks: [MonthlyOnRepeat.WeekTop]) -> MonthlyOnRepeat.WeekTop? {
        guard number >= 1, number <= weeks.count else { return nil }
        return weeks[number - 1]
    }
}

// MARK: - The switch

/// The switch on the "Your month" card's settings, under "Show the month's most replayed focus song".
struct FocusMusicMonthlyJoeySwitch: View {
    @AppStorage(FocusMusicMonthlyJoey.key) private var isOn = true
    @ObservedObject private var played = FocusMusicPlayed.shared

    var body: some View {
        Toggle("Joey can answer \u{201C}what were my top songs each week this month?\u{201D}", isOn: $isOn)
            .font(.callout)
            .disabled(!played.isOn)
            .help(played.isOn
                  ? "Ask Joey, typed or out loud: \u{201C}what were my top songs each week this month?\u{201D} or \u{201C}…last month?\u{201D}. Then \u{201C}copy that\u{201D}, \u{201C}play the second one\u{201D} or \u{201C}save them all\u{201D}. Copying only uses this Mac's clipboard."
                  : "Needs \u{201C}Remember what played in each block\u{201D} (Focus screen, \u{201C}Music while focusing\u{201D})")
    }
}

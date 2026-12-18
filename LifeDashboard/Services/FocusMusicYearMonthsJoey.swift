import SwiftUI

// MARK: - Ask Joey "what were my top songs each month this year?"

/// Ask Joey "what were my top songs each month this year?" (28 Nov): Joey reads the same
/// month-by-month list as "Copy as list" on "On repeat, month by month" on the Review screen's
/// "Your year" card (Views/YearlyOnRepeat.swift), typed or out loud: each month's most replayed
/// focus song ("March: Holocene by Bon Iver, 6 plays"), January first, numbered. Each month is
/// counted exactly like the card's month chips (twice or more), so the numbers match.
///
/// Then "copy that" puts the list on the clipboard in the card's exact words (heading and one line
/// per month; "with Spotify links" adds each song's link), "play the March one" or "play the second
/// one" plays that month's song in Spotify, and "save the first one" / "save them all" puts it in
/// "Songs that kept you going" for the area it played in most. "…last year?" and "…in 2025?" work
/// too (up to five years back, as far as the remembered blocks go). In January it answers for the
/// year that just ended, like the "Your year" card.
///
/// Joey's focus_music tool, actions year_months, copy_year_months, play_year_months and
/// save_year_months, routed first in AssistantTools. It only reads what "Remember what played in
/// each block" already wrote down (Services/FocusMusicPlayed.swift), so it follows that switch;
/// saving follows the heart switch on "Songs that kept you going". Switch: Review screen, "Your
/// year" card settings, under "Show the year's most replayed focus song": "Joey can answer “what
/// were my top songs each month this year?”" (UserDefaults yearlyAsk.monthsList, on). Copying only
/// uses this Mac's clipboard; nothing new is stored or goes online; Tap In untouched.
@MainActor
enum FocusMusicYearMonthsJoey {
    static let key = "yearlyAsk.monthsList"
    /// The focus_music actions this answers.
    static let actions: Set<String> = ["year_months", "copy_year_months", "play_year_months", "save_year_months"]
    /// How many years back it can go (like get_year and "what was my song of the year?").
    static let furthestYear = 5

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Turns Joey's year (0 = this year, 1 = last year, or a year like 2025) into years back.
    private static func yearsBack(_ asked: Int?, now: Date) -> Int {
        let thisYear = Calendar.current.component(.year, from: now)
        guard let asked else { return YearlyReview.shared.defaultYearsBack }
        let back = asked >= 1900 ? thisYear - asked : asked
        return min(max(back, 0), furthestYear)
    }

    /// The year as the "Your year" card's list sees it (only its start and "is this year" are used),
    /// without working out the whole year's review.
    private static func yearSummary(_ back: Int, now: Date) -> YearSummary {
        let cal = Calendar.current
        let start = YearlyReview.yearStart(yearsBack: back)
        let days = cal.range(of: .day, in: .year, for: start)?.count ?? 365
        return YearSummary(start: start, months: [], isCurrent: cal.isDate(start, equalTo: now, toGranularity: .year),
                           daysInYear: days)
    }

    /// The first day of the month after `start`.
    private static func monthEnd(_ start: Date) -> Date {
        Calendar.current.date(byAdding: .month, value: 1, to: start) ?? Day.adding(31, to: start)
    }

    /// Each started month of the year with a song that played twice or more, January first, counted
    /// exactly like the card's "On repeat, month by month" chips, whatever the tile's own switch says.
    private static func monthTops(_ year: YearSummary) -> [YearlyOnRepeat.MonthTop] {
        let cal = Calendar.current
        let today = Day.start()
        return (0..<12).compactMap { i -> YearlyOnRepeat.MonthTop? in
            guard let start = cal.date(byAdding: .month, value: i, to: year.start), start <= today else { return nil }
            return YearlyOnRepeat.top(from: start, to: monthEnd(start)).map { YearlyOnRepeat.MonthTop(start: start, entry: $0) }
        }
    }

    /// "this year", "last year", or "in 2024".
    private static func whenText(_ year: YearSummary, back: Int) -> String {
        if year.isCurrent { return "this year" }
        if back == 1 { return "last year" }
        return "in " + String(Calendar.current.component(.year, from: year.start))
    }

    // MARK: Joey's focus_music tool

    /// Joey's answer, or nil for the other focus_music actions.
    static func joey(action: String, number: Int?, year asked: Int?, withLinks: Bool) async -> String? {
        guard actions.contains(action) else { return nil }
        guard isOn else {
            return "Answering about the top song of each month is switched off (Review screen, \u{201C}Your year\u{201D} card settings, \u{201C}Joey can answer \u{2018}what were my top songs each month this year?\u{2019}\u{201D}). Say so in one short sentence."
        }
        let played = FocusMusicPlayed.shared
        guard played.isOn else {
            return "Remembering what played in each block is switched off (Focus screen, \u{201C}Music while focusing\u{201D} panel, \u{201C}Remember what played in each block\u{201D}), so there are no top songs to list. Say so in one short sentence."
        }
        let now = Date()
        let back = yearsBack(asked, now: now)
        let year = yearSummary(back, now: now)
        let found = monthTops(year)
        let when = whenText(year, back: back)
        let cutShort = YearlyOnRepeat.mayBeCutShort(year) ? " " + YearlyOnRepeat.cutShortNote : ""

        guard !found.isEmpty else {
            if played.blocks.isEmpty {
                return "No focus block with its own music has been written down yet, so there are no top songs. Once Music while focusing plays for a block, its songs are remembered. Say so briefly."
            }
            return "No month \(when) had a focus song that played twice or more, so there's no month-by-month list.\(cutShort) Say so briefly."
        }
        let saved = FocusMusicSaved.shared

        switch action {
        case "copy_year_months":
            let text = YearlyOnRepeat.listText(found, year: year, withHeading: true, withLinks: withLinks)
            MacActions.copyToClipboard(text)
            return "Copied the list of each month's top focus song \(when) (\(found.count) month\(found.count == 1 ? "" : "s")\(withLinks ? ", with Spotify links" : "")) to the clipboard, ready to paste into a message or note. Confirm in a few words."

        case "play_year_months":
            guard let one = pick(number ?? 1, from: found) else {
                return "The list \(when) has \(found.count) month\(found.count == 1 ? "" : "s"). Ask which month's song to play (1 = the first month in the list)."
            }
            guard await SpotifyService.shared.play(uri: one.entry.trackID) else {
                return "Spotify didn't start \(YearlyOnRepeat.title(one.entry)). It may not be open or signed in. Say so briefly."
            }
            return "Playing \(YearlyOnRepeat.title(one.entry)) in Spotify. Confirm in a few words."

        case "save_year_months":
            guard saved.isOn else {
                return "Saving songs is switched off (Focus screen, \u{201C}Songs that kept you going\u{201D}, the switch at its top right). Say so in one short sentence."
            }
            let picked: [YearlyOnRepeat.MonthTop]
            if number == 0 {
                // The same song can top two months; save it once.
                var seen = Set<String>()
                picked = found.filter { seen.insert($0.entry.trackID).inserted }
            } else if let one = pick(number ?? 1, from: found) {
                picked = [one]
            } else {
                return "The list \(when) only has \(found.count) month\(found.count == 1 ? "" : "s"). Ask which one they meant."
            }
            var added: [String] = []
            var already: [String] = []
            for month in picked {
                let entry = month.entry
                let areaName = FocusMusicSaved.areaName(entry.area)
                // The newest block it played in that month names the saved song (as the chips' hearts do).
                let blockName = YearlyOnRepeat.blockName(entry.trackID, from: month.start, to: monthEnd(month.start))
                if saved.savePlayed(trackID: entry.trackID, name: entry.name, artist: entry.artist,
                                    area: entry.area, blockName: blockName) {
                    added.append("\(YearlyOnRepeat.title(entry)) for \(areaName)")
                } else {
                    already.append("\(YearlyOnRepeat.title(entry)) (\(areaName))")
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

        default: // year_months
            let lines = found.enumerated().map { offset, month -> String in
                let entry = month.entry
                var text = "\(offset + 1). " + month.start.formatted(.dateTime.month(.wide))
                    + ": \(YearlyOnRepeat.title(entry)) (\(FocusMusicWeekly.count(entry))"
                if let area = entry.area { text += ", mostly \(area.title)" }
                if saved.isSaved(entry.trackID, area: entry.area) { text += ", already saved" }
                return text + ")"
            }
            let distinct = Set(found.map(\.entry.trackID)).count
            let yearNumber = String(Calendar.current.component(.year, from: year.start))
            var reply = "The user's most replayed focus song each month of \(yearNumber)\(year.isCurrent ? " so far" : "") (songs that played twice or more; months without one are left out), January first: "
                + lines.joined(separator: "; ") + "."
            if distinct < found.count { reply += " The same song topped more than one month." }
            reply += cutShort
            reply += " Read it as a short list, one month per line (for a spoken answer, one short sentence per month)."
            reply += " Offer to copy it to the clipboard (focus_music copy_year_months, same year; with_links true adds Spotify links), play a month's song (play_year_months with number, its place in this list, so for \u{201C}the March one\u{201D} use March's number)"
            if saved.isOn { reply += " or save one (save_year_months with number; 0 saves them all, each for the area it played in most)" }
            reply += ". It's the same list as \u{201C}Copy as list\u{201D} on \u{201C}On repeat, month by month\u{201D} on the Review screen's \u{201C}Your year\u{201D} card."
            return reply
        }
    }

    /// 1 = the first month in the list, 2 = the second…
    private static func pick(_ number: Int, from months: [YearlyOnRepeat.MonthTop]) -> YearlyOnRepeat.MonthTop? {
        guard number >= 1, number <= months.count else { return nil }
        return months[number - 1]
    }
}

// MARK: - The switch

/// The switch on the "Your year" card's settings, under "Show the year's most replayed focus song".
struct FocusMusicYearMonthsJoeySwitch: View {
    @AppStorage(FocusMusicYearMonthsJoey.key) private var isOn = true
    @ObservedObject private var played = FocusMusicPlayed.shared

    var body: some View {
        Toggle("Joey can answer \u{201C}what were my top songs each month this year?\u{201D}", isOn: $isOn)
            .font(.callout)
            .disabled(!played.isOn)
            .help(played.isOn
                  ? "Ask Joey, typed or out loud: \u{201C}what were my top songs each month this year?\u{201D}, \u{201C}…last year?\u{201D} or \u{201C}…in 2025?\u{201D}. Then \u{201C}copy that\u{201D}, \u{201C}play the March one\u{201D} or \u{201C}save them all\u{201D}. Copying only uses this Mac's clipboard."
                  : "Needs \u{201C}Remember what played in each block\u{201D} (Focus screen, \u{201C}Music while focusing\u{201D})")
    }
}

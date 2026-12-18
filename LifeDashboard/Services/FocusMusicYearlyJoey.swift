import SwiftUI

// MARK: - Ask Joey "what was my song of the year?"

/// Ask Joey "what was my song of the year?" (28 Nov): Joey names the year's most replayed focus
/// song and the runner-up, typed or out loud, and can play either one in Spotify ("play it", "play
/// the runner-up") or save it to "Songs that kept you going" ("save it", "save them both"). It's the
/// same song as the "On repeat" tile on the Review screen's "Your year" card and the welcome screen's
/// "Your song of 2026" card (Views/YearlyOnRepeat.swift, TapIn/WelcomeSongOfYear.swift): the one that
/// played most (twice or more) in the focus blocks that started that year, from "Remember what played
/// in each block" (Services/FocusMusicPlayed.swift). Up to five songs are listed, numbered, so "play
/// the third one" works too.
///
/// Extras: "what was my song of last year?" / "…of 2025?" (year, as far back as the remembered blocks
/// go), and "what was my Mind song of the year?" (only that area's blocks). In January it answers for
/// the year that just ended, like the "Your year" card.
///
/// Joey's focus_music tool, actions yearly, play_yearly and save_yearly, routed first in
/// AssistantTools. It only reads what's already written down, so it follows "Remember what played in
/// each block" (Focus screen, "Music while focusing"); saving follows the heart switch on "Songs that
/// kept you going". Switch: Review screen, "Your year" card settings, under "Show the year's most
/// replayed focus song": "Joey can answer “what was my song of the year?”" (UserDefaults
/// yearlyAsk.songOfYear, on). Nothing new is stored or goes online; Tap In untouched.
@MainActor
enum FocusMusicYearlyJoey {
    static let key = "yearlyAsk.songOfYear"
    /// The focus_music actions this answers.
    static let actions: Set<String> = ["yearly", "play_yearly", "save_yearly"]
    /// How many years back it can go (like get_year).
    static let furthestYear = 5

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// One year's list, counted the same way as the "Your year" tile.
    private struct Year {
        var number: Int
        var start: Date
        var end: Date
        var blocks: [FocusMusicPlayed.Block]
        var top: [FocusMusicWeekly.Entry]
        /// True while the year is still running.
        var soFar: Bool
        /// True when the remembered blocks may not reach back to the year's start.
        var partial: Bool
        /// True when the top song was also the year before's top song.
        var topLastYearToo: Bool
    }

    /// Turns Joey's year (0 = this year, 1 = last year, or a year like 2025) into years back.
    private static func yearsBack(_ asked: Int?, now: Date) -> Int {
        let thisYear = Calendar.current.component(.year, from: now)
        guard let asked else { return YearlyReview.shared.defaultYearsBack }
        let back = asked >= 1900 ? thisYear - asked : asked
        return min(max(back, 0), furthestYear)
    }

    private static func year(_ back: Int, area: LifeArea?, now: Date = Date()) -> Year? {
        let cal = Calendar.current
        let number = cal.component(.year, from: now) - back
        guard let start = cal.date(from: DateComponents(year: number, month: 1, day: 1)) else { return nil }
        let end = YearlyOnRepeat.end(of: start)
        var blocks = YearlyOnRepeat.blocks(from: start, to: end)
        if let area { blocks = blocks.filter { $0.area == area } }
        // "now" at the year's start, so FocusMusicWeekly's own start-of-week check keeps every block.
        let entries = FocusMusicWeekly.entries(blocks, now: start)
        let top = Array(entries.filter { $0.plays >= FocusMusicWeekly.fewestPlays }.prefix(FocusMusicWeekly.limit))
        let all = FocusMusicPlayed.shared.blocks
        let oldest = all.map(\.start).min() ?? now
        let partial = all.count >= FocusMusicPlayed.keepBlocks && oldest > start
        var lastYearToo = false
        if area == nil, let first = top.first,
           let before = cal.date(byAdding: .year, value: -1, to: start),
           let previous = YearlyOnRepeat.top(from: before, to: start) {
            lastYearToo = previous.trackID == first.trackID
        }
        let today = cal.dateComponents([.month, .day], from: now)
        let soFar = now < end && !(today.month == 12 && today.day == 31)
        return Year(number: number, start: start, end: end, blocks: blocks, top: top,
                    soFar: soFar, partial: partial, topLastYearToo: lastYearToo)
    }

    private static func title(_ entry: FocusMusicWeekly.Entry) -> String {
        YearlyOnRepeat.title(entry)
    }

    // MARK: Joey's focus_music tool, actions yearly, play_yearly and save_yearly

    /// Joey's answer, or nil for the other focus_music actions.
    static func joey(action: String, number: Int?, year asked: Int?, area areaText: String) async -> String? {
        guard actions.contains(action) else { return nil }
        guard isOn else {
            return "Answering about the song of the year is switched off (Review screen, \u{201C}Your year\u{201D} card settings, \u{201C}Joey can answer \u{2018}what was my song of the year?\u{2019}\u{201D}). Say so in one short sentence."
        }
        let played = FocusMusicPlayed.shared
        guard played.isOn else {
            return "Remembering what played in each block is switched off (Focus screen, \u{201C}Music while focusing\u{201D} panel, \u{201C}Remember what played in each block\u{201D}), so there's no song of the year. Say so in one short sentence."
        }
        let now = Date()
        let area = FocusMusicMix.area(from: areaText)
        guard let found = year(yearsBack(asked, now: now), area: area, now: now) else {
            return "That year couldn't be worked out. Ask which year they mean."
        }
        let scope = area.map { " in \($0.title) blocks" } ?? ""
        let when = "\(found.number)" + (found.soFar ? " so far" : "")
        let cutShort = found.partial ? " Only the last \(FocusMusicPlayed.keepBlocks) blocks with music are remembered, so the start of \(found.number) may be missing." : ""

        guard !found.blocks.isEmpty else {
            if played.blocks.isEmpty {
                return "No focus block with its own music has been written down yet, so there's no song of the year. Once Music while focusing plays for a block, its songs are remembered. Say so briefly."
            }
            return "No focus block\(scope) had its own music in \(when).\(cutShort) Say so briefly."
        }
        let blockCount = "\(found.blocks.count) focus block\(found.blocks.count == 1 ? "" : "s")"
        guard !found.top.isEmpty else {
            return "Across \(blockCount)\(scope) in \(when), no song has played twice yet, so there's no song of the year.\(cutShort) Say so briefly."
        }
        let saved = FocusMusicSaved.shared

        switch action {
        case "play_yearly":
            let entry: FocusMusicWeekly.Entry
            switch pick(number ?? 1, from: found.top) {
            case .one(let one): entry = one
            case .all, .none:
                return "The list for \(when)\(scope) has \(found.top.count) song\(found.top.count == 1 ? "" : "s"). Ask which one to play (1 = the song of the year, 2 = the runner-up)."
            }
            guard await SpotifyService.shared.play(uri: entry.trackID) else {
                return "Spotify didn't start \(title(entry)). It may not be open or signed in. Say so briefly."
            }
            return "Playing \(title(entry)) in Spotify. Confirm in a few words."

        case "save_yearly":
            guard saved.isOn else {
                return "Saving songs is switched off (Focus screen, \u{201C}Songs that kept you going\u{201D}, the switch at its top right). Say so in one short sentence."
            }
            let picked: [FocusMusicWeekly.Entry]
            switch pick(number ?? 1, from: found.top) {
            case .one(let one): picked = [one]
            case .all: picked = found.top
            case .none:
                return "The list for \(when)\(scope) only has \(found.top.count) song\(found.top.count == 1 ? "" : "s"). Ask which one they meant."
            }
            var added: [String] = []
            var already: [String] = []
            for entry in picked {
                let areaName = FocusMusicSaved.areaName(entry.area)
                // The newest block it played in that year names the saved song (as the tile's heart does).
                let blockName = YearlyOnRepeat.blockName(entry.trackID, from: found.start, to: found.end)
                if saved.savePlayed(trackID: entry.trackID, name: entry.name, artist: entry.artist,
                                    area: entry.area, blockName: blockName) {
                    added.append("\(title(entry)) for \(areaName)")
                } else {
                    already.append("\(title(entry)) (\(areaName))")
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

        default: // yearly
            let lines = found.top.enumerated().map { offset, entry -> String in
                var text = "\(offset + 1). \(title(entry)) (\(FocusMusicWeekly.count(entry))"
                if area == nil, let home = entry.area { text += ", mostly \(home.title)" }
                if saved.isSaved(entry.trackID, area: entry.area) { text += ", already saved for \(FocusMusicSaved.areaName(entry.area))" }
                return text + ")"
            }
            let top = found.top[0]
            var reply = "The user's most replayed focus song\(scope) of \(when), across \(blockCount): \(title(top))."
            if found.top.count > 1 { reply += " The runner-up is \(title(found.top[1]))." }
            if found.topLastYearToo { reply += " It was the top song of \(found.number - 1) too." }
            reply += " The full list, most played first: " + lines.joined(separator: "; ") + "."
            reply += cutShort
            reply += " Answer warmly in one or two sentences: the song of the year, how many plays, and the runner-up (for a spoken answer, leave out the rest of the list unless asked)."
            reply += " Offer to play it (focus_music play_yearly with number, 1 = the song of the year, 2 = the runner-up, the same year and area as now)"
            if saved.isOn { reply += " or save it to the songs that kept the user going (save_yearly with number; 0 saves the whole list; each saves for the area it played in most)" }
            reply += "."
            if area == nil { reply += " It's the same song as the \u{201C}On repeat\u{201D} tile on the Review screen's \u{201C}Your year\u{201D} card." }
            return reply
        }
    }

    private enum Picked {
        case one(FocusMusicWeekly.Entry)
        case all
        case none
    }

    /// 1 = the top song, 2 = the runner-up…, 0 = all of them.
    private static func pick(_ number: Int, from top: [FocusMusicWeekly.Entry]) -> Picked {
        if number == 0 { return .all }
        guard number >= 1, number <= top.count else { return .none }
        return .one(top[number - 1])
    }
}

// MARK: - The switch

/// The switch on the "Your year" card's settings, under "Show the year's most replayed focus song".
struct FocusMusicYearlyJoeySwitch: View {
    @AppStorage(FocusMusicYearlyJoey.key) private var isOn = true
    @ObservedObject private var played = FocusMusicPlayed.shared

    var body: some View {
        Toggle("Joey can answer \u{201C}what was my song of the year?\u{201D}", isOn: $isOn)
            .font(.callout)
            .disabled(!played.isOn)
            .help(played.isOn
                  ? "Ask Joey, typed or out loud: \u{201C}what was my song of the year?\u{201D}, \u{201C}…of last year?\u{201D}, \u{201C}…in my Mind blocks?\u{201D}. Then \u{201C}play it\u{201D}, \u{201C}play the runner-up\u{201D} or \u{201C}save it\u{201D}."
                  : "Needs \u{201C}Remember what played in each block\u{201D} (Focus screen, \u{201C}Music while focusing\u{201D})")
    }
}

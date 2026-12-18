import Foundation

// MARK: - Ask Joey "what's been on repeat this week?"

/// Ask Joey "what's been on repeat this week?" (28 Nov): Joey reads the same list as the "Most
/// replayed this week" card on the Focus screen (Services/FocusMusicWeekly.swift), typed or out loud:
/// the songs that played twice or more across this week's focus blocks, most played first, each with
/// how many plays, in how many blocks and the area it played in most. Then "save the top one" (or
/// "save the second one", "save them all") puts it in "Songs that kept you going" for that area, just
/// like the card's heart.
///
/// Extras: "what was on repeat last week?" (week 1, as far back as the remembered blocks go), and
/// "what's been on repeat in my Mind blocks?" (only that area's blocks, so the songs save for Mind).
///
/// Joey's focus_music tool, actions weekly and save_weekly, routed first in AssistantTools. It only
/// reads what "Remember what played in each block" already wrote down (Services/FocusMusicPlayed.swift),
/// so it follows that switch (Focus screen, "Music while focusing" panel); saving follows the heart
/// switch at the top right of "Songs that kept you going". Nothing new is stored or goes online;
/// Tap In untouched.
@MainActor
enum FocusMusicWeeklyJoey {
    /// The focus_music actions this answers.
    static let actions: Set<String> = ["weekly", "save_weekly"]
    /// How far back "last week" can go (the remembered blocks are the last 30).
    static let furthestWeek = 4

    /// One week's list, worked out the same way as the card.
    private struct Week {
        var start: Date
        var blocks: [FocusMusicPlayed.Block]
        var top: [FocusMusicWeekly.Entry]
        /// True when the oldest remembered block is newer than the week's start, so the week may be cut short.
        var partial: Bool
    }

    private static func week(_ index: Int, area: LifeArea?, now: Date = Date()) -> Week {
        let all = FocusMusicPlayed.shared.blocks
        let thisWeek = Day.startOfWeek(now)
        let start = index == 0 ? thisWeek : Day.startOfWeek(Day.adding(-7 * index, to: thisWeek))
        let end = index == 0 ? Date.distantFuture : Day.startOfWeek(Day.adding(7, to: start))
        var blocks = all.filter { $0.start >= start && $0.start < end && !$0.songs.isEmpty }
        if let area { blocks = blocks.filter { $0.area == area } }
        // The card's counting, with "now" placed inside the asked week so its start is the same.
        let entries = FocusMusicWeekly.entries(blocks, now: start.addingTimeInterval(6 * 3600))
        let top = Array(entries.filter { $0.plays >= FocusMusicWeekly.fewestPlays }.prefix(FocusMusicWeekly.limit))
        let oldest = all.map(\.start).min() ?? now
        let partial = index > 0 && all.count >= FocusMusicPlayed.keepBlocks && oldest > start
        return Week(start: start, blocks: blocks, top: top, partial: partial)
    }

    /// "this week", "last week", "2 weeks ago"
    private static func label(_ index: Int) -> String {
        switch index {
        case 0: return "this week"
        case 1: return "last week"
        default: return "\(index) weeks ago"
        }
    }

    private static func title(_ entry: FocusMusicWeekly.Entry) -> String {
        "\u{201C}\(entry.name)\u{201D}" + (entry.artist.isEmpty ? "" : " by \(entry.artist)")
    }

    // MARK: Joey's focus_music tool, actions weekly and save_weekly

    /// Joey's answer, or nil for the other focus_music actions.
    static func joey(action: String, number: Int?, week weekNumber: Int?, area areaText: String) -> String? {
        guard actions.contains(action) else { return nil }
        let played = FocusMusicPlayed.shared
        guard played.isOn else {
            return "Remembering what played in each block is switched off (Focus screen, \u{201C}Music while focusing\u{201D} panel, \u{201C}Remember what played in each block\u{201D}), so there's no list of songs on repeat. Say so in one short sentence."
        }
        let index = min(max(weekNumber ?? 0, 0), furthestWeek)
        let area = FocusMusicMix.area(from: areaText)
        let found = week(index, area: area)
        let when = label(index)
        let since = found.start.formatted(.dateTime.weekday(.wide).day().month(.wide))
        let scope = area.map { " in \($0.title) blocks" } ?? ""

        guard !found.blocks.isEmpty else {
            if played.blocks.isEmpty {
                return "No focus block with its own music has been written down yet. Once Music while focusing plays for a block, its songs are remembered and the ones that come back show up here. Say so briefly."
            }
            return "No focus block\(scope) had its own music \(when) (since \(since))." + (found.partial ? " Only the last \(FocusMusicPlayed.keepBlocks) blocks are remembered, so that week may be gone." : "") + " Say so briefly."
        }
        let blockCount = "\(found.blocks.count) focus block\(found.blocks.count == 1 ? "" : "s")"

        if action == "weekly" {
            guard !found.top.isEmpty else {
                return "Across \(blockCount)\(scope) \(when) (since \(since)), no song has played twice yet. Say so briefly; songs that come back will show up (and on the Focus screen's \u{201C}Most replayed this week\u{201D} card)."
            }
            let saved = FocusMusicSaved.shared
            let lines = found.top.enumerated().map { offset, entry -> String in
                var text = "\(offset + 1). \(title(entry)) (\(FocusMusicWeekly.count(entry))"
                if area == nil, let home = entry.area { text += ", mostly \(home.title)" }
                if saved.isSaved(entry.trackID, area: entry.area) { text += ", already saved for \(FocusMusicSaved.areaName(entry.area))" }
                return text + ")"
            }
            var reply = "The songs on repeat across \(blockCount)\(scope) \(when) (since \(since)), most played first: "
                + lines.joined(separator: "; ") + ". "
            if found.partial { reply += "Only the last \(FocusMusicPlayed.keepBlocks) blocks are remembered, so the start of that week may be missing. " }
            reply += "Read them briefly with their numbers (for a spoken answer, the top two or three and how many more). "
            if saved.isOn {
                reply += "Offer to save any to the songs that kept the user going (\u{201C}save the top one\u{201D}: focus_music save_weekly with number, the same week and area as now; number 0 saves them all). Each saves for the area it played in most."
            }
            if index == 0, area == nil { reply += " It's the same list as the \u{201C}Most replayed this week\u{201D} card on the Focus screen." }
            return reply
        }

        // save_weekly
        let saved = FocusMusicSaved.shared
        guard saved.isOn else {
            return "Saving songs is switched off (Focus screen, \u{201C}Songs that kept you going\u{201D}, the switch at its top right). Say so in one short sentence."
        }
        guard !found.top.isEmpty else {
            return "Nothing played twice \(when)\(scope), so there's no list to save from. Say so briefly."
        }
        guard let number else {
            return "Which song? Call focus_music weekly first, then save_weekly with the song's number (1 = the top one, 0 for all of them)."
        }
        guard number >= 0, number <= found.top.count else {
            return "The list \(when) only has \(found.top.count) song\(found.top.count == 1 ? "" : "s"). Ask which one they meant."
        }
        let picked = number == 0 ? found.top : [found.top[number - 1]]
        var added: [String] = []
        var already: [String] = []
        for entry in picked {
            let areaName = FocusMusicSaved.areaName(entry.area)
            // The newest block it played in gives the saved song its block name (as the card's heart does).
            let blockName = found.blocks.first { block in block.songs.contains { $0.trackID == entry.trackID } }?.name ?? ""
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
    }
}

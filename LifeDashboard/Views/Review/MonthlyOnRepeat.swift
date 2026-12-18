import SwiftUI
import AppKit

// MARK: - "On repeat" in the monthly review

/// "On repeat" in the monthly review (28 Nov): the month's most replayed focus song, as a tile on
/// the "Your month" card right after "Focus time", with a play button and a heart. It counts the
/// songs that "Remember what played in each block" wrote down (Services/FocusMusicPlayed.swift) for
/// the focus blocks that started in the card's month (from the 1st, whichever month the arrows
/// show), the same way as the weekly "On repeat" tile (Views/WeeklyOnRepeat.swift) and the Focus
/// screen's "Most replayed this week" card (Services/FocusMusicWeekly.swift), and shows the top song
/// if it played twice or more. The heart saves it to "Songs that kept you going" for the area it
/// played in most, or takes it off. A small line says whether it was also last month's top song.
///
/// The same song goes into "Copy as text" and Save to Journal ("On repeat: …"), and Joey hears it
/// when you ask how your month went (get_month). Only the last 100 blocks are remembered, so an old
/// or very busy month may be cut short (the tile's hover and Joey say so). Nothing new is written
/// down; it only reads the played lists.
/// Switch: Review screen, "Your month" card, "Show the month's most replayed focus song" (on;
/// UserDefaults monthlyReview.onRepeat; greyed out while "Remember what played in each block" is
/// off).
/// Copy (28 Nov): a copy icon on the tile puts "My most replayed focus song this month: Holocene by Bon Iver
/// (9 plays)" on the clipboard; right-click it for a version with the Spotify link. Switch indented
/// under the tile's own: "Copy button on the tile" (UserDefaults monthlyReview.onRepeatCopy, on).
/// Copy weeks as list (28 Nov): a list icon next to Copy puts each week's top focus song on the
/// clipboard, one per line ("Week of 2 Nov: Holocene by Bon Iver (9 plays)") under a short heading;
/// right-click for no heading or Spotify links. The weeks are the month's Monday-to-Sunday weeks whose
/// Sunday falls in it (like "Area goals" on the card), each counted exactly like the "Your week" tile.
/// Switch indented under the tile's own: "Copy weeks as list" (monthlyReview.onRepeatCopyList, on).
/// Kept on this Mac only, nothing goes online; Tap In untouched.
@MainActor
enum MonthlyOnRepeat {
    static let key = "monthlyReview.onRepeat"
    /// The Copy button on the tile (28 Nov). On by default.
    static let copyKey = "monthlyReview.onRepeatCopy"
    /// "Copy weeks as list" on the tile (28 Nov). On by default.
    static let copyListKey = "monthlyReview.onRepeatCopyList"

    /// One week's top song, for "Copy weeks as list".
    struct WeekTop: Identifiable {
        var start: Date
        var entry: FocusMusicWeekly.Entry
        var id: Date { start }
    }

    /// Each started week of the month (Monday to Sunday, Sunday in the month) with a song that played
    /// twice or more, counted the same way as the "Your week" tile (WeeklyOnRepeat.top).
    static func weeks(_ month: MonthSummary) -> [WeekTop] {
        guard isOn else { return [] }
        return MonthlyAreaGoals.weekStarts(of: month.start).compactMap { start in
            WeeklyOnRepeat.top(MonthlyAreaGoals.week(start)).map { WeekTop(start: start, entry: $0) }
        }
    }

    /// "Week of 2 Nov: Holocene by Bon Iver (9 plays)"
    static func weekLine(_ week: WeekTop) -> String {
        let entry = week.entry
        return "Week of " + week.start.formatted(.dateTime.day().month(.abbreviated)) + ": " + entry.name
            + (entry.artist.isEmpty ? "" : " by " + entry.artist) + " (\(entry.plays) plays)"
    }

    /// "Copy weeks as list": each week's top song, one per line, under a short heading:
    /// "My most replayed focus song each week of November so far:" then "Week of 2 Nov: …".
    /// withHeading false leaves the heading off; withLinks puts each song's Spotify link on the line after it.
    static func listText(_ weeks: [WeekTop], month: MonthSummary,
                         withHeading: Bool = true, withLinks: Bool = false) -> String {
        var lines: [String] = []
        if withHeading {
            let sameYear = Calendar.current.isDate(month.start, equalTo: Date(), toGranularity: .year)
            let name = month.start.formatted(sameYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
            lines.append("My most replayed focus song each week of " + name + (month.isCurrent ? " so far" : "") + ":")
        }
        for week in weeks {
            lines.append(weekLine(week))
            if withLinks, let link = TodaySongOfYear.spotifyLink(week.entry.trackID) { lines.append(link) }
        }
        return lines.joined(separator: "\n")
    }

    /// Which month the share line talks about: "this month", or "in October" (with the year when it isn't this year).
    static func shareWhen(_ month: MonthSummary) -> String {
        if month.isCurrent { return "this month" }
        let sameYear = Calendar.current.isDate(month.start, equalTo: Date(), toGranularity: .year)
        return "in " + month.start.formatted(sameYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
    }

    /// The line Copy puts on the clipboard, to paste into a message:
    /// "My most replayed focus song this month: Holocene by Bon Iver (9 plays)".
    /// withLink adds the song's Spotify link on a second line (right-click, "Copy with Spotify link"),
    /// the same link as the song of the year's Copy (TodaySongOfYear.spotifyLink).
    static func shareText(_ entry: FocusMusicWeekly.Entry, month: MonthSummary, withLink: Bool = false) -> String {
        var text = "My most replayed focus song " + shareWhen(month) + ": " + entry.name
            + (entry.artist.isEmpty ? "" : " by " + entry.artist) + " (\(entry.plays) plays)"
        if withLink, let link = TodaySongOfYear.spotifyLink(entry.trackID) { text += "\n" + link }
        return text
    }

    /// The switch on the card, and "Remember what played in each block" on the Focus screen.
    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? true) && FocusMusicPlayed.shared.isOn
    }

    /// The first day of the month after this one.
    static func end(of start: Date) -> Date {
        Calendar.current.date(byAdding: .month, value: 1, to: start) ?? Day.adding(MonthlyReview.length(of: start), to: start)
    }

    /// The month's blocks that started in it and played songs.
    static func blocks(start: Date) -> [FocusMusicPlayed.Block] {
        let end = end(of: start)
        return FocusMusicPlayed.shared.blocks.filter { $0.start >= start && $0.start < end && !$0.songs.isEmpty }
    }

    /// The month's most replayed song (twice or more), counted like the weekly tile.
    static func top(start: Date) -> FocusMusicWeekly.Entry? {
        guard isOn else { return nil }
        let blocks = blocks(start: start)
        guard !blocks.isEmpty else { return nil }
        // "now" at the month's start, so FocusMusicWeekly's own start-of-week check keeps every block.
        let entries = FocusMusicWeekly.entries(blocks, now: start)
        return entries.first { $0.plays >= FocusMusicWeekly.fewestPlays }
    }

    static func top(_ month: MonthSummary) -> FocusMusicWeekly.Entry? { top(start: month.start) }

    /// The month before's top song, to say "top last month too".
    static func topBefore(_ month: MonthSummary) -> FocusMusicWeekly.Entry? {
        guard let start = Calendar.current.date(byAdding: .month, value: -1, to: month.start) else { return nil }
        return top(start: start)
    }

    /// True when the remembered blocks may not reach back to the month's start (only the last 100 are kept).
    static func mayBeCutShort(_ month: MonthSummary) -> Bool {
        let all = FocusMusicPlayed.shared.blocks
        guard all.count >= FocusMusicPlayed.keepBlocks, let oldest = all.map(\.start).min() else { return false }
        return oldest > month.start
    }

    /// "“Holocene” by Bon Iver"
    static func title(_ entry: FocusMusicWeekly.Entry) -> String {
        WeeklyOnRepeat.title(entry)
    }

    /// A line for Copy as text and Save to Journal.
    static func textLine(_ month: MonthSummary) -> String? {
        guard let entry = top(month) else { return nil }
        return "On repeat: \(title(entry)), \(FocusMusicWeekly.count(entry))"
    }

    /// A line for Joey's get_month.
    static func joeyLine(_ month: MonthSummary) -> String? {
        guard let entry = top(month) else { return nil }
        let area = entry.area.map { ", mostly in \($0.title) blocks" } ?? ""
        let saved = FocusMusicSaved.shared.isSaved(entry.trackID, area: entry.area) ? " (already saved to the songs that kept the user going)" : ""
        var line = "Most replayed focus song that month: \(title(entry)), \(FocusMusicWeekly.count(entry))\(area)\(saved)."
        if let before = topBefore(month), before.trackID == entry.trackID { line += " It was the top song the month before too." }
        if mayBeCutShort(month) { line += " Only the last \(FocusMusicPlayed.keepBlocks) blocks with music are remembered, so the start of the month may be missing." }
        return line
    }
}

// MARK: - The tile

/// The tile on the "Your month" card, right after "Focus time". Hidden when no song played twice.
struct MonthlyOnRepeatTile: View {
    var month: MonthSummary
    @AppStorage(MonthlyOnRepeat.key) private var isOn = true
    @AppStorage(MonthlyOnRepeat.copyKey) private var copyOn = true
    @AppStorage(MonthlyOnRepeat.copyListKey) private var copyListOn = true
    @ObservedObject private var played = FocusMusicPlayed.shared
    @ObservedObject private var saved = FocusMusicSaved.shared
    @State private var playing = false
    /// True for two seconds after Copy, so the button shows a tick.
    @State private var copied = false
    /// True for two seconds after "Copy weeks as list", so its button shows a tick.
    @State private var listCopied = false

    var body: some View {
        if isOn, played.isOn, let entry = MonthlyOnRepeat.top(month) {
            tile(entry)
        }
    }

    private func tile(_ entry: FocusMusicWeekly.Entry) -> some View {
        let isSaved = saved.isSaved(entry.trackID, area: entry.area)
        let areaName = FocusMusicSaved.areaName(entry.area)
        let again = MonthlyOnRepeat.topBefore(month)?.trackID == entry.trackID
        let cutShort = MonthlyOnRepeat.mayBeCutShort(month)
        // "Copy weeks as list" only makes sense with two or more weeks that had a top song.
        let weeks = copyListOn ? MonthlyOnRepeat.weeks(month) : []
        return Surface(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Label("On repeat", systemImage: "repeat")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .help("The song that played most in this month's focus blocks."
                              + (cutShort ? " Only the last \(FocusMusicPlayed.keepBlocks) blocks with music are remembered, so the start of the month may be missing." : ""))
                    Spacer(minLength: 4)
                    if copyOn {
                        Button {
                            copy(entry)
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .foregroundStyle(copied ? Theme.accent : Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(copied ? "Copied"
                              : "Copy \u{201C}\(MonthlyOnRepeat.shareText(entry, month: month))\u{201D} to paste into a message. Right-click for a version with the Spotify link.")
                        .contextMenu {
                            Button("Copy") { copy(entry) }
                            if TodaySongOfYear.spotifyLink(entry.trackID) != nil {
                                Button("Copy with Spotify link") { copy(entry, withLink: true) }
                            }
                        }
                        .accessibilityLabel(copied ? "Copied" : "Copy the month's most replayed song as text")
                    }
                    if weeks.count >= 2 {
                        // "Copy weeks as list" (28 Nov): each week's top song, one per line.
                        Button {
                            copyList(weeks)
                        } label: {
                            Image(systemName: listCopied ? "checkmark" : "list.bullet.clipboard")
                                .foregroundStyle(listCopied ? Theme.accent : Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(listCopied ? "Copied"
                              : "Copy each week's top song as a list, one per line (\u{201C}\(MonthlyOnRepeat.weekLine(weeks[0]))\u{201D}\u{2026}), to paste into a message or note. Weeks run Monday to Sunday, like \u{201C}Your week\u{201D}. Right-click for the list without its heading, or with Spotify links.")
                        .contextMenu {
                            Button("Copy weeks as list") { copyList(weeks) }
                            Button("Copy weeks as list without the heading") { copyList(weeks, withHeading: false) }
                            if weeks.contains(where: { TodaySongOfYear.spotifyLink($0.entry.trackID) != nil }) {
                                Button("Copy weeks as list with Spotify links") { copyList(weeks, withLinks: true) }
                            }
                        }
                        .accessibilityLabel(listCopied ? "Copied" : "Copy each week's top song as a list")
                    }
                    Button {
                        playing = true
                        Task {
                            if !(await SpotifyService.shared.play(uri: entry.trackID)) {
                                NSSound.beep()
                            }
                            playing = false
                        }
                    } label: {
                        if playing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "play.fill")
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(playing)
                    .help("Play \u{201C}\(entry.name)\u{201D} in Spotify")
                    .accessibilityLabel("Play \(entry.name)")
                    if saved.isOn {
                        Button {
                            toggle(entry)
                        } label: {
                            Image(systemName: isSaved ? "heart.fill" : "heart")
                                .foregroundStyle(isSaved ? Color.pink : Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(isSaved ? "Saved for \(areaName). Click to take it off."
                              : "Save it to \u{201C}Songs that kept you going\u{201D} for \(areaName)")
                        .accessibilityLabel(isSaved ? "Saved song, remove" : "Save this song")
                    }
                }
                Text(entry.name)
                    .font(.stat(20))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(MonthlyOnRepeat.title(entry))
                HStack(spacing: 4) {
                    if let area = entry.area {
                        Circle().fill(area.color).frame(width: 6, height: 6)
                    }
                    Text((entry.artist.isEmpty ? "" : entry.artist + " · ") + FocusMusicWeekly.count(entry))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if again {
                        Text("· top last month too")
                            .lineLimit(1)
                            .layoutPriority(-1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    /// Copy: puts the share line on the clipboard and shows a tick for two seconds
    /// (same as the song of the year's Copy on Today).
    private func copy(_ entry: FocusMusicWeekly.Entry, withLink: Bool = false) {
        MacActions.copyToClipboard(MonthlyOnRepeat.shareText(entry, month: month, withLink: withLink))
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeOut(duration: 0.15)) { copied = false }
        }
    }

    /// "Copy weeks as list": puts the weeks' list on the clipboard and shows a tick for two seconds.
    private func copyList(_ weeks: [MonthlyOnRepeat.WeekTop], withHeading: Bool = true, withLinks: Bool = false) {
        MacActions.copyToClipboard(MonthlyOnRepeat.listText(weeks, month: month, withHeading: withHeading, withLinks: withLinks))
        withAnimation(.easeOut(duration: 0.15)) { listCopied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeOut(duration: 0.15)) { listCopied = false }
        }
    }

    /// The heart: saves the song for the area it played in most, or takes it off.
    private func toggle(_ entry: FocusMusicWeekly.Entry) {
        if let existing = saved.songs.first(where: { $0.trackID == entry.trackID && $0.area == entry.area }) {
            saved.remove(existing)
        } else {
            // The newest block it played in that month gives the saved song its block name.
            let blockName = MonthlyOnRepeat.blocks(start: month.start)
                .sorted { $0.start > $1.start }
                .first { block in block.songs.contains { $0.trackID == entry.trackID } }?.name ?? ""
            _ = saved.savePlayed(trackID: entry.trackID, name: entry.name, artist: entry.artist,
                                 area: entry.area, blockName: blockName)
        }
    }
}

// MARK: - The switch

/// The switch on the "Your month" card, with the other row switches.
struct MonthlyOnRepeatSwitch: View {
    @AppStorage(MonthlyOnRepeat.key) private var isOn = true
    @AppStorage(MonthlyOnRepeat.copyKey) private var copyOn = true
    @AppStorage(MonthlyOnRepeat.copyListKey) private var copyListOn = true
    @ObservedObject private var played = FocusMusicPlayed.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            toggle
            // The Copy button on the tile, under the tile's own switch.
            Toggle("Copy button on the tile (\u{201C}My most replayed focus song this month: \u{2026} (9 plays)\u{201D})", isOn: $copyOn)
                .font(.callout)
                .padding(.leading, 20)
                .disabled(!isOn || !played.isOn)
                .help("A copy button on the \u{201C}On repeat\u{201D} tile puts \u{201C}My most replayed focus song this month: song by artist (9 plays)\u{201D} on the clipboard, to paste into a message. Right-click it for a version with the Spotify link. Nothing is sent anywhere.")
            // "Copy weeks as list" on the tile (28 Nov).
            Toggle("\u{201C}Copy weeks as list\u{201D} on the tile (\u{201C}Week of 2 Nov: Holocene by Bon Iver (9 plays)\u{201D}, one per line)", isOn: $copyListOn)
                .font(.callout)
                .padding(.leading, 20)
                .disabled(!isOn || !played.isOn)
                .help("A list button on the \u{201C}On repeat\u{201D} tile, shown when two or more weeks of the month had a top song, puts each week's top focus song on the clipboard, one per line, to paste into a message or note. Right-click it for the list without its heading, or with Spotify links. Nothing is sent anywhere.")
            // Ask Joey "what were my top songs each week this month?" (Services/FocusMusicMonthlyJoey.swift, 28 Nov).
            FocusMusicMonthlyJoeySwitch()
                .padding(.leading, 20)
        }
    }

    private var toggle: some View {
        Toggle("Show the month's most replayed focus song", isOn: $isOn)
            .font(.callout)
            .disabled(!played.isOn)
            .help(played.isOn
                  ? "An \u{201C}On repeat\u{201D} tile next to Focus time, with play and a heart. Also adds a line to Copy as text, Save to Journal and what Joey knows about the month."
                  : "Needs \u{201C}Remember what played in each block\u{201D} (Focus screen, \u{201C}Music while focusing\u{201D})")
    }
}

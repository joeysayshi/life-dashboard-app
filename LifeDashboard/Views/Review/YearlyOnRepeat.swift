import SwiftUI
import AppKit

// MARK: - "On repeat" in the yearly review

/// "On repeat" in the yearly review (28 Nov): the year's most replayed focus song, as a tile on the
/// "Your year" card right after "Focus time", with a play button and a heart, and a small row under
/// the months, "On repeat, month by month", with the top song of each month (each with play and a
/// heart too). It counts the songs that "Remember what played in each block" wrote down
/// (Services/FocusMusicPlayed.swift) for the focus blocks that started in the card's year (or in
/// each month), the same way as the monthly tile (Views/MonthlyOnRepeat.swift), the weekly tile
/// (Views/WeeklyOnRepeat.swift) and the Focus screen's "Most replayed this week" card
/// (Services/FocusMusicWeekly.swift). A song needs to have played twice or more. The heart saves it
/// to "Songs that kept you going" for the area it played in most, or takes it off. A small line says
/// whether it was also last year's top song.
///
/// The same songs go into "Copy as text" and Save to Journal ("On repeat: …" and "On repeat by
/// month: …"), and Joey hears them when you ask how your year went (get_year). Only the last 400
/// blocks with music are remembered, so a very busy year may be cut short at its start (the hover
/// and Joey say so). Nothing new is written down; it only reads the played lists.
/// Switch: Review screen, "Your year" card, "Show the year's most replayed focus song" (on;
/// UserDefaults yearlyReview.onRepeat; greyed out while "Remember what played in each block" is
/// off). Kept on this Mac only, nothing goes online; Tap In untouched.
/// Copy (28 Nov): a copy icon on the tile puts "My most replayed focus song of 2026 so far: Holocene
/// by Bon Iver (23 plays)" on the clipboard, and right-clicking a month in "On repeat, month by
/// month" offers "Copy" ("My most replayed focus song in March: …"). Both have a version with the
/// Spotify link. Switch indented under the tile's own: "Copy button on the tile and Copy on each
/// month" (UserDefaults yearlyReview.onRepeatCopy, on). Only copies to this Mac's clipboard.
/// Copy as list (28 Nov): a "Copy as list" button on "On repeat, month by month" copies every month's
/// top song, one per line ("Jan: Holocene by Bon Iver (6 plays)") under a short heading; right-click
/// for no heading or Spotify links. Switch indented under the tile's own (yearlyReview.onRepeatCopyList, on).
@MainActor
enum YearlyOnRepeat {
    static let key = "yearlyReview.onRepeat"
    /// The Copy button on the tile and "Copy" on each month's right-click menu (28 Nov). On by default.
    static let copyKey = "yearlyReview.onRepeatCopy"
    /// "Copy as list" on the month-by-month row (28 Nov). On by default.
    static let copyListKey = "yearlyReview.onRepeatCopyList"

    /// "Copy as list": every month's top song, one per line, under a short heading:
    /// "My most replayed focus song each month of 2026 so far:" then "Jan: Holocene by Bon Iver (6 plays)".
    /// withHeading false leaves the heading off; withLinks puts each song's Spotify link on the line after it.
    static func listText(_ months: [MonthTop], year: YearSummary,
                         withHeading: Bool = true, withLinks: Bool = false) -> String {
        var lines: [String] = []
        if withHeading {
            let number = String(Calendar.current.component(.year, from: year.start))
            lines.append("My most replayed focus song each month of " + number + (year.isCurrent ? " so far" : "") + ":")
        }
        for month in months {
            let entry = month.entry
            lines.append(MonthlyReview.shortName(month.start) + ": " + entry.name
                         + (entry.artist.isEmpty ? "" : " by " + entry.artist) + " (\(entry.plays) plays)")
            if withLinks, let link = TodaySongOfYear.spotifyLink(entry.trackID) { lines.append(link) }
        }
        return lines.joined(separator: "\n")
    }

    /// "My most replayed focus song of 2026 so far: Holocene by Bon Iver (23 plays)".
    /// "so far" while it's still this year. withLink adds the Spotify link on a second line.
    static func shareText(_ entry: FocusMusicWeekly.Entry, year: YearSummary, withLink: Bool = false) -> String {
        let number = String(Calendar.current.component(.year, from: year.start))
        return line("of " + number + (year.isCurrent ? " so far" : ""), entry, withLink: withLink)
    }

    /// Which month a month's share line talks about: "this month", "in March", or "in March 2025"
    /// when it isn't this year (same wording as the monthly tile's Copy).
    static func shareWhen(month start: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDate(start, equalTo: now, toGranularity: .month) { return "this month" }
        let sameYear = cal.isDate(start, equalTo: now, toGranularity: .year)
        return "in " + start.formatted(sameYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
    }

    /// "My most replayed focus song in March: Holocene by Bon Iver (6 plays)".
    static func shareText(_ month: MonthTop, withLink: Bool = false) -> String {
        line(shareWhen(month: month.start), month.entry, withLink: withLink)
    }

    private static func line(_ when: String, _ entry: FocusMusicWeekly.Entry, withLink: Bool) -> String {
        var text = "My most replayed focus song " + when + ": " + entry.name
            + (entry.artist.isEmpty ? "" : " by " + entry.artist) + " (\(entry.plays) plays)"
        if withLink, let link = TodaySongOfYear.spotifyLink(entry.trackID) { text += "\n" + link }
        return text
    }

    /// One month's top song, for the month-by-month row.
    struct MonthTop: Identifiable {
        var start: Date
        var entry: FocusMusicWeekly.Entry
        var id: Date { start }
    }

    /// The switch on the card, and "Remember what played in each block" on the Focus screen.
    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? true) && FocusMusicPlayed.shared.isOn
    }

    /// The blocks that started in [start, end) and played songs.
    static func blocks(from start: Date, to end: Date) -> [FocusMusicPlayed.Block] {
        FocusMusicPlayed.shared.blocks.filter { $0.start >= start && $0.start < end && !$0.songs.isEmpty }
    }

    /// The first day of the next year.
    static func end(of start: Date) -> Date {
        Calendar.current.date(byAdding: .year, value: 1, to: start) ?? Day.adding(366, to: start)
    }

    /// The most replayed song (twice or more) in [start, end), counted like the weekly tile.
    static func top(from start: Date, to end: Date) -> FocusMusicWeekly.Entry? {
        let blocks = blocks(from: start, to: end)
        guard !blocks.isEmpty else { return nil }
        // "now" at the period's start, so FocusMusicWeekly's own start-of-week check keeps every block.
        let entries = FocusMusicWeekly.entries(blocks, now: start)
        return entries.first { $0.plays >= FocusMusicWeekly.fewestPlays }
    }

    /// The year's most replayed song.
    static func top(_ year: YearSummary) -> FocusMusicWeekly.Entry? {
        guard isOn else { return nil }
        return top(from: year.start, to: end(of: year.start))
    }

    /// Last year's top song, to say "top last year too".
    static func topBefore(_ year: YearSummary) -> FocusMusicWeekly.Entry? {
        guard isOn, let start = Calendar.current.date(byAdding: .year, value: -1, to: year.start) else { return nil }
        return top(from: start, to: year.start)
    }

    /// The top song of each month that has started, January first; months with none are left out.
    static func months(_ year: YearSummary) -> [MonthTop] {
        guard isOn else { return [] }
        return year.months.compactMap { month in
            let end = Calendar.current.date(byAdding: .month, value: 1, to: month.start) ?? Day.adding(31, to: month.start)
            return top(from: month.start, to: end).map { MonthTop(start: month.start, entry: $0) }
        }
    }

    /// True when the remembered blocks may not reach back to the year's start (only the last 400 are kept).
    static func mayBeCutShort(_ year: YearSummary) -> Bool {
        let all = FocusMusicPlayed.shared.blocks
        guard all.count >= FocusMusicPlayed.keepBlocks, let oldest = all.map(\.start).min() else { return false }
        return oldest > year.start
    }

    static var cutShortNote: String {
        "Only the last \(FocusMusicPlayed.keepBlocks) blocks with music are remembered, so the start of the year may be missing."
    }

    /// "“Holocene” by Bon Iver"
    static func title(_ entry: FocusMusicWeekly.Entry) -> String {
        WeeklyOnRepeat.title(entry)
    }

    /// The newest block a song played in within [start, end), to name the saved song.
    static func blockName(_ trackID: String, from start: Date, to end: Date) -> String {
        blocks(from: start, to: end)
            .sorted { $0.start > $1.start }
            .first { block in block.songs.contains { $0.trackID == trackID } }?.name ?? ""
    }

    /// Lines for Copy as text and Save to Journal.
    static func textLines(_ year: YearSummary) -> [String] {
        var lines: [String] = []
        if let entry = top(year) {
            lines.append("On repeat: \(title(entry)), \(FocusMusicWeekly.count(entry))")
        }
        let months = months(year)
        if months.count >= 2 {
            let each = months.map { "\(MonthlyReview.shortName($0.start)) \u{201C}\($0.entry.name)\u{201D}" }
            lines.append("On repeat by month: " + each.joined(separator: ", "))
        }
        return lines
    }

    /// A line for Joey's get_year.
    static func joeyLine(_ year: YearSummary) -> String? {
        guard let entry = top(year) else { return nil }
        let area = entry.area.map { ", mostly in \($0.title) blocks" } ?? ""
        let saved = FocusMusicSaved.shared.isSaved(entry.trackID, area: entry.area) ? " (already saved to the songs that kept the user going)" : ""
        var line = "Most replayed focus song that year: \(title(entry)), \(FocusMusicWeekly.count(entry))\(area)\(saved)."
        if let before = topBefore(year), before.trackID == entry.trackID { line += " It was the top song the year before too." }
        let months = months(year)
        if months.count >= 2 {
            let each = months.map { "\(MonthlyReview.shortName($0.start)) \(title($0.entry)) (\($0.entry.plays) plays)" }
            line += " Top focus song of each month: " + each.joined(separator: "; ") + "."
        }
        if mayBeCutShort(year) { line += " " + cutShortNote }
        // Playing or saving it goes through focus_music (Services/FocusMusicYearlyJoey.swift).
        if FocusMusicYearlyJoey.isOn { line += " To play or save it, use focus_music play_yearly or save_yearly." }
        return line
    }
}

// MARK: - Play and heart

/// The play button and the heart, shared by the tile and the month-by-month row.
private struct YearlyOnRepeatButtons: View {
    var entry: FocusMusicWeekly.Entry
    /// Where to look for the block that names a saved song (the year, or one month).
    var from: Date
    var to: Date
    @ObservedObject private var saved = FocusMusicSaved.shared
    @State private var playing = false

    var body: some View {
        let isSaved = saved.isSaved(entry.trackID, area: entry.area)
        let areaName = FocusMusicSaved.areaName(entry.area)
        HStack(spacing: 6) {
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
                    toggle()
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
    }

    /// The heart: saves the song for the area it played in most, or takes it off.
    private func toggle() {
        if let existing = saved.songs.first(where: { $0.trackID == entry.trackID && $0.area == entry.area }) {
            saved.remove(existing)
        } else {
            _ = saved.savePlayed(trackID: entry.trackID, name: entry.name, artist: entry.artist,
                                 area: entry.area,
                                 blockName: YearlyOnRepeat.blockName(entry.trackID, from: from, to: to))
        }
    }
}

// MARK: - The tile

/// The tile on the "Your year" card, right after "Focus time". Hidden when no song played twice.
struct YearlyOnRepeatTile: View {
    var year: YearSummary
    @AppStorage(YearlyOnRepeat.key) private var isOn = true
    @AppStorage(YearlyOnRepeat.copyKey) private var copyOn = true
    @ObservedObject private var played = FocusMusicPlayed.shared
    /// True for two seconds after Copy, so the button shows a tick.
    @State private var copied = false

    var body: some View {
        if isOn, played.isOn, let entry = YearlyOnRepeat.top(year) {
            tile(entry)
        }
    }

    private func tile(_ entry: FocusMusicWeekly.Entry) -> some View {
        let again = YearlyOnRepeat.topBefore(year)?.trackID == entry.trackID
        let cutShort = YearlyOnRepeat.mayBeCutShort(year)
        return Surface(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Label("On repeat", systemImage: "repeat")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .help("The song that played most in this year's focus blocks."
                              + (cutShort ? " " + YearlyOnRepeat.cutShortNote : "")
                              + (FocusMusicYearlyJoey.isOn ? " Ask Joey \u{201C}what was my song of the year?\u{201D}" : ""))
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
                              : "Copy \u{201C}\(YearlyOnRepeat.shareText(entry, year: year))\u{201D} to paste into a message. Right-click for a version with the Spotify link.")
                        .contextMenu {
                            Button("Copy") { copy(entry) }
                            if TodaySongOfYear.spotifyLink(entry.trackID) != nil {
                                Button("Copy with Spotify link") { copy(entry, withLink: true) }
                            }
                        }
                        .accessibilityLabel(copied ? "Copied" : "Copy the year's most replayed song as text")
                    }
                    YearlyOnRepeatButtons(entry: entry, from: year.start, to: YearlyOnRepeat.end(of: year.start))
                }
                Text(entry.name)
                    .font(.stat(20))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(YearlyOnRepeat.title(entry))
                HStack(spacing: 4) {
                    if let area = entry.area {
                        Circle().fill(area.color).frame(width: 6, height: 6)
                    }
                    Text((entry.artist.isEmpty ? "" : entry.artist + " · ") + FocusMusicWeekly.count(entry))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if again {
                        Text("· top last year too")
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
    /// (same as the monthly tile's Copy).
    private func copy(_ entry: FocusMusicWeekly.Entry, withLink: Bool = false) {
        MacActions.copyToClipboard(YearlyOnRepeat.shareText(entry, year: year, withLink: withLink))
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeOut(duration: 0.15)) { copied = false }
        }
    }
}

// MARK: - Month by month

/// "On repeat, month by month": the top focus song of each month, under the months grid.
/// Shown when at least two months have one.
struct YearlyOnRepeatMonthsRow: View {
    var year: YearSummary
    @AppStorage(YearlyOnRepeat.key) private var isOn = true
    @AppStorage(YearlyOnRepeat.copyListKey) private var copyListOn = true
    @ObservedObject private var played = FocusMusicPlayed.shared
    /// True for two seconds after "Copy as list", so the button shows a tick.
    @State private var listCopied = false

    var body: some View {
        if isOn, played.isOn {
            let months = YearlyOnRepeat.months(year)
            if months.count >= 2 {
                content(months)
            }
        }
    }

    private func content(_ months: [YearlyOnRepeat.MonthTop]) -> some View {
        let different = Set(months.map(\.entry.trackID)).count
        let yearTop = YearlyOnRepeat.top(year)?.trackID
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: "repeat")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.secondary.opacity(0.1)))
                VStack(alignment: .leading, spacing: 3) {
                    Text("On repeat, month by month")
                        .font(.body.weight(.semibold))
                    Text(detail(months.count, different: different))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if copyListOn {
                    // "Copy as list" (28 Nov): every month's top song, one per line.
                    Button {
                        copyList(months)
                    } label: {
                        Label(listCopied ? "Copied" : "Copy as list",
                              systemImage: listCopied ? "checkmark" : "list.bullet.clipboard")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help(listCopied ? "Copied"
                          : "Copy every month's top song as a list, one per line (\u{201C}\(YearlyOnRepeat.listText(Array(months.prefix(1)), year: year, withHeading: false))\u{201D}\u{2026}), to paste into a message or note. Right-click for the list without its heading, or with Spotify links.")
                    .contextMenu {
                        Button("Copy as list") { copyList(months) }
                        Button("Copy as list without the heading") { copyList(months, withHeading: false) }
                        if months.contains(where: { TodaySongOfYear.spotifyLink($0.entry.trackID) != nil }) {
                            Button("Copy as list with Spotify links") { copyList(months, withLinks: true) }
                        }
                    }
                    .accessibilityLabel(listCopied ? "Copied" : "Copy every month's top song as a list")
                }
                Button {
                    Router.shared.pane = .focus
                } label: {
                    Label("Saved songs", systemImage: "heart")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("\u{201C}Songs that kept you going\u{201D} is on the Focus screen")
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 8, alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                ForEach(months) { month in
                    YearlyOnRepeatMonthChip(month: month, isYearTop: month.entry.trackID == yearTop)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    /// "The top focus song of 7 months · 5 different songs"
    private func detail(_ count: Int, different: Int) -> String {
        var text = "The top focus song of \(count) months · \(different) different \(different == 1 ? "song" : "songs")"
        if YearlyOnRepeat.mayBeCutShort(year) { text += " · only the last \(FocusMusicPlayed.keepBlocks) blocks are kept" }
        return text
    }

    /// "Copy as list": puts the months' list on the clipboard and shows a tick for two seconds.
    private func copyList(_ months: [YearlyOnRepeat.MonthTop], withHeading: Bool = true, withLinks: Bool = false) {
        MacActions.copyToClipboard(YearlyOnRepeat.listText(months, year: year, withHeading: withHeading, withLinks: withLinks))
        withAnimation(.easeOut(duration: 0.15)) { listCopied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeOut(duration: 0.15)) { listCopied = false }
        }
    }
}

/// One month in "On repeat, month by month": the month, its top song, play and a heart.
/// Right-click for "Copy" and "Copy with Spotify link" (28 Nov; switch yearlyReview.onRepeatCopy).
private struct YearlyOnRepeatMonthChip: View {
    var month: YearlyOnRepeat.MonthTop
    var isYearTop: Bool
    @AppStorage(YearlyOnRepeat.copyKey) private var copyOn = true
    /// True for two seconds after Copy, so the month's name shows a tick.
    @State private var copied = false

    var body: some View {
        let entry = month.entry
        let end = Calendar.current.date(byAdding: .month, value: 1, to: month.start) ?? Day.adding(31, to: month.start)
        return HStack(alignment: .center, spacing: 8) {
            // The month's name turns into a tick for two seconds after Copy.
            Group {
                if copied {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.accent)
                        .help("Copied")
                } else {
                    Text(MonthlyReview.shortName(month.start))
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 34, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(entry.name)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if isYearTop {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.accent)
                            .help("The year's most replayed song")
                    }
                }
                HStack(spacing: 4) {
                    if let area = entry.area {
                        Circle().fill(area.color).frame(width: 6, height: 6)
                    }
                    Text((entry.artist.isEmpty ? "" : entry.artist + " · ") + "\(entry.plays) plays")
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .help(YearlyOnRepeat.title(entry) + ", " + FocusMusicWeekly.count(entry))
            Spacer(minLength: 4)
            YearlyOnRepeatButtons(entry: entry, from: month.start, to: end)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
        .contentShape(Rectangle())
        .contextMenu {
            if copyOn {
                Button("Copy") { copy() }
                if TodaySongOfYear.spotifyLink(entry.trackID) != nil {
                    Button("Copy with Spotify link") { copy(withLink: true) }
                }
            }
        }
    }

    /// Copy: puts "My most replayed focus song in March: …" on the clipboard, tick for two seconds.
    private func copy(withLink: Bool = false) {
        MacActions.copyToClipboard(YearlyOnRepeat.shareText(month, withLink: withLink))
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeOut(duration: 0.15)) { copied = false }
        }
    }
}

// MARK: - The switch

/// The switch on the "Your year" card, with the other row switches.
struct YearlyOnRepeatSwitch: View {
    @AppStorage(YearlyOnRepeat.key) private var isOn = true
    @AppStorage(YearlyOnRepeat.copyKey) private var copyOn = true
    @AppStorage(YearlyOnRepeat.copyListKey) private var copyListOn = true
    @ObservedObject private var played = FocusMusicPlayed.shared

    var body: some View {
        Toggle("Show the year's most replayed focus song", isOn: $isOn)
            .font(.callout)
            .disabled(!played.isOn)
            .help(played.isOn
                  ? "An \u{201C}On repeat\u{201D} tile next to Focus time and the top song of each month, with play and a heart. Also adds lines to Copy as text, Save to Journal and what Joey knows about the year."
                  : "Needs \u{201C}Remember what played in each block\u{201D} (Focus screen, \u{201C}Music while focusing\u{201D})")
        // The Copy button on the tile and "Copy" on each month (28 Nov), under the tile's own switch.
        Toggle("Copy button on the tile, and Copy on each month (\u{201C}My most replayed focus song of 2026: \u{2026} (23 plays)\u{201D})", isOn: $copyOn)
            .font(.callout)
            .padding(.leading, 20)
            .disabled(!isOn || !played.isOn)
            .help("A copy button on the \u{201C}On repeat\u{201D} tile puts \u{201C}My most replayed focus song of 2026: song by artist (23 plays)\u{201D} on the clipboard, to paste into a message. Right-click a month in \u{201C}On repeat, month by month\u{201D} for \u{201C}Copy\u{201D}. Both have a version with the Spotify link. Nothing is sent anywhere.")
        // "Copy as list" on the month-by-month row (28 Nov).
        Toggle("\u{201C}Copy as list\u{201D} on \u{201C}On repeat, month by month\u{201D} (\u{201C}Jan: Holocene by Bon Iver (6 plays)\u{201D}, one per line)", isOn: $copyListOn)
            .font(.callout)
            .padding(.leading, 20)
            .disabled(!isOn || !played.isOn)
            .help("A \u{201C}Copy as list\u{201D} button on the month-by-month row puts every month's top focus song on the clipboard, one per line, to paste into a message or note. Right-click it for the list without its heading, or with Spotify links. Nothing is sent anywhere.")
        // Ask Joey "what was my song of the year?" (Services/FocusMusicYearlyJoey.swift).
        FocusMusicYearlyJoeySwitch()
        // Ask Joey "what were my top songs each month this year?" (Services/FocusMusicYearMonthsJoey.swift, 28 Nov).
        FocusMusicYearMonthsJoeySwitch()
            .padding(.leading, 20)
    }
}

import SwiftUI
import AppKit

/// "Song of the year" in the ⌘K box (28 Nov): type "song of the year" (or "my song of the year",
/// "song of last year", "song of 2025") and the year's most replayed focus song shows first, under
/// "Your song of 2026": the song, with its artist, "23 plays in 12 blocks" and the area it played in
/// most, then the runner-up as a second row. Return plays it in Spotify; ⌘↩ saves it to "Songs that
/// kept you going" for the area it played in most (⌘↩ again takes it off, and the box stays open);
/// ⌘K also has "Open Your year" (Review screen).
/// It's the same song as the "On repeat" tile on the Review screen's "Your year" card, the welcome
/// screen's "Your song of 2026" card and Joey's answer (Views/YearlyOnRepeat.swift,
/// TapIn/WelcomeSongOfYear.swift, Services/FocusMusicYearlyJoey.swift): the one that played most
/// (twice or more) in the focus blocks that started that year, from "Remember what played in each
/// block" (Services/FocusMusicPlayed.swift). In January it answers for the year that just ended,
/// like the "Your year" card; before 31 Dec it says "so far". Typing asks for it, so it works any
/// time of year and still answers after the welcome card was closed with ×.
/// When there's nothing to show, one quiet row under the top result says why and Return opens the
/// Review screen. It never switches anything on by itself.
///
/// Switch: Settings, Search, "Focus from the search box": "Song of the year when you type
/// “song of the year”" (UserDefaults launcher.songOfYear, on). Only reads what's already written
/// down; nothing new is stored or goes online; Tap In untouched.
@MainActor
enum SongOfYearPalette {
    static let key = "launcher.songOfYear"
    static let quietID = "focus.songOfYear.none"

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    // MARK: Reading what was typed

    /// Which year was asked for, as years back (0 = this year, 1 = last year), or nil when it isn't
    /// about the song of the year.
    static func yearsBack(_ query: String, now: Date = Date()) -> Int? {
        var text = query.trimmingCharacters(in: .whitespaces).lowercased()
        while text.hasSuffix("?") { text.removeLast() }
        text = text.replacingOccurrences(of: "\u{2019}", with: "'")
        text = text.trimmingCharacters(in: .whitespaces)
        let usual = YearlyReview.opensOnLastYear ? 1 : 0
        // "song of" being typed on its own.
        if text == "song of" || text == "songs of" { return usual }
        guard let range = text.range(of: "song of ") ?? text.range(of: "songs of ") else { return nil }
        // Only a few little words may come before it: "my", "what was my", "top"…
        let before = text[..<range.lowerBound].split(separator: " ").map(String.init)
        let allowed: Set<String> = ["my", "the", "top", "what", "what's", "whats", "was", "is", "your", "our"]
        guard before.allSatisfy({ allowed.contains($0) }) else { return nil }
        let rest = String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        if rest.isEmpty { return usual }
        // "2025" (or "202" while typing it).
        if rest.allSatisfy(\.isNumber) {
            guard rest.count == 4, let asked = Int(rest) else { return usual }
            let thisYear = Calendar.current.component(.year, from: now)
            guard asked <= thisYear else { return nil }
            return min(thisYear - asked, FocusMusicYearlyJoey.furthestYear)
        }
        // "last year", or part of it.
        if rest.count >= 2, "last year".hasPrefix(rest) { return 1 }
        // "the year", "this year", "the year so far", or part of one.
        for phrase in ["the year so far", "this year so far"] where phrase.hasPrefix(rest) || rest == phrase {
            return phrase.hasPrefix("this") || rest.hasSuffix("so far") ? 0 : usual
        }
        return nil
    }

    // MARK: The year's song

    /// The year's top song and runner-up, counted the same way as the "Your year" tile. Unlike the
    /// welcome card, no New Year window, no × and no card switch: typing asks for it.
    static func pick(yearsBack back: Int, now: Date = Date()) -> WelcomeSongOfYear.Pick? {
        let cal = Calendar.current
        let number = cal.component(.year, from: now) - back
        guard let start = cal.date(from: DateComponents(year: number, month: 1, day: 1)) else { return nil }
        let end = YearlyOnRepeat.end(of: start)
        let blocks = YearlyOnRepeat.blocks(from: start, to: end)
        guard !blocks.isEmpty else { return nil }
        // "now" at the year's start, so FocusMusicWeekly's own start-of-week check keeps every block.
        let entries = FocusMusicWeekly.entries(blocks, now: start)
            .filter { $0.plays >= FocusMusicWeekly.fewestPlays }
        guard let top = entries.first else { return nil }
        var lastYearToo = false
        if let before = cal.date(byAdding: .year, value: -1, to: start),
           let previous = YearlyOnRepeat.top(from: before, to: start) {
            lastYearToo = previous.trackID == top.trackID
        }
        let today = cal.dateComponents([.month, .day], from: now)
        let soFar = now < end && !(today.month == 12 && today.day == 31)
        return WelcomeSongOfYear.Pick(year: number, start: start, end: end, top: top,
                                      runnerUp: entries.dropFirst().first, soFar: soFar,
                                      topLastYearToo: lastYearToo)
    }

    // MARK: Rows for the search box

    static func rows(_ query: String) -> [PaletteCommand] {
        guard isOn, let back = yearsBack(query) else { return [] }
        let number = Calendar.current.component(.year, from: Date()) - back
        guard FocusMusicPlayed.shared.isOn else {
            return [quietRow("Turn on \u{201C}Remember what played in each block\u{201D}",
                             "Focus screen, \u{201C}Music while focusing\u{201D}: then your song of the year shows here",
                             opens: .focus)]
        }
        guard let pick = pick(yearsBack: back) else {
            let start = Calendar.current.date(from: DateComponents(year: number, month: 1, day: 1)) ?? Date()
            let hadMusic = !YearlyOnRepeat.blocks(from: start, to: YearlyOnRepeat.end(of: start)).isEmpty
            let cutShort = YearlyOnRepeat.mayBeCutShortFrom(start) ? "  ·  " + YearlyOnRepeat.cutShortNote : ""
            return [quietRow(hadMusic ? "No song played twice in your \(String(number)) focus blocks yet"
                                      : "No focus block had its own music in \(String(number))",
                             "Once a song plays twice or more in your blocks, it shows here" + cutShort,
                             opens: .review)]
        }
        var result = [row(pick.top, pick: pick, isTop: true)]
        if let second = pick.runnerUp {
            result.append(row(second, pick: pick, isTop: false))
        }
        return result
    }

    private static func group(_ pick: WelcomeSongOfYear.Pick) -> String {
        "Your song of \(String(pick.year))" + (pick.soFar ? " so far" : "")
    }

    /// One song: Return plays it, ⌘↩ saves it (or takes it off).
    private static func row(_ entry: FocusMusicWeekly.Entry, pick: WelcomeSongOfYear.Pick, isTop: Bool) -> PaletteCommand {
        let saved = FocusMusicSaved.shared
        let isSaved = saved.isSaved(entry.trackID, area: entry.area)
        let areaName = FocusMusicSaved.areaName(entry.area)
        var subtitle = isTop ? "" : "Runner-up  ·  "
        if !entry.artist.isEmpty { subtitle += entry.artist + "  ·  " }
        subtitle += FocusMusicWeekly.count(entry)
        if let area = entry.area { subtitle += "  ·  mostly \(area.title)" }
        if isTop && pick.topLastYearToo { subtitle += "  ·  top last year too" }
        var actions: [PaletteAction] = []
        if saved.isOn {
            actions.append(PaletteAction(title: isSaved ? "Take it off \(areaName)" : "Save for \(areaName)",
                                         symbol: isSaved ? "heart.slash" : "heart", closes: false) {
                toggle(entry, pick: pick)
            })
        }
        actions.append(PaletteAction(title: "Open Your year", symbol: "chart.bar.fill") {
            Router.shared.pane = .review
        })
        let accessory: String
        if isSaved { accessory = "Saved for \(areaName)" }
        else { accessory = isTop ? "Song of \(String(pick.year))" : "Runner-up" }
        return PaletteCommand(id: "focus.songOfYear.\(isTop ? "top" : "second")",
                              title: entry.name,
                              subtitle: subtitle,
                              symbol: isTop ? (isSaved ? "star.fill" : "star") : "2.circle",
                              group: group(pick),
                              keywords: "song of the year on repeat most replayed \(entry.artist) \(areaName)",
                              accessory: accessory,
                              verb: "Play in Spotify",
                              actions: actions, remember: false) {
            Task {
                if !(await SpotifyService.shared.play(uri: entry.trackID)) { NSSound.beep() }
            }
        }
    }

    /// Saves the song for the area it played in most, or takes it off (as the welcome card's heart).
    private static func toggle(_ entry: FocusMusicWeekly.Entry, pick: WelcomeSongOfYear.Pick) {
        let saved = FocusMusicSaved.shared
        if let existing = saved.songs.first(where: { $0.trackID == entry.trackID && $0.area == entry.area }) {
            saved.remove(existing)
        } else {
            _ = saved.savePlayed(trackID: entry.trackID, name: entry.name, artist: entry.artist,
                                 area: entry.area,
                                 blockName: YearlyOnRepeat.blockName(entry.trackID, from: pick.start, to: pick.end))
        }
    }

    /// Nothing to show: one row saying why. Return opens the screen that helps.
    private static func quietRow(_ title: String, _ subtitle: String, opens pane: Pane) -> PaletteCommand {
        PaletteCommand(id: quietID,
                       title: title,
                       subtitle: subtitle,
                       symbol: "star",
                       group: "Song of the year",
                       keywords: "song of the year on repeat",
                       accessory: pane == .review ? "Your year" : "Focus music",
                       verb: pane == .review ? "Open Your year" : "Open Focus",
                       remember: false) {
            Router.shared.pane = pane
        }
    }

    /// Song rows go first; the quiet row goes right under the top result. Anything with the same id
    /// is left out.
    static func place(_ rows: [PaletteCommand], into found: [PaletteCommand]) -> [PaletteCommand] {
        guard !rows.isEmpty else { return found }
        let ids = Set(rows.map(\.id))
        let rest = found.filter { !ids.contains($0.id) }
        if rows.count == 1, rows[0].id == quietID, let top = rest.first {
            return [top] + rows + Array(rest.dropFirst())
        }
        return rows + rest
    }
}

/// The switch in Settings, Search, under "Focus from the search box".
struct SongOfYearPaletteSettings: View {
    @AppStorage(SongOfYearPalette.key) private var isOn = true

    var body: some View {
        Toggle("Song of the year when you type \u{201C}song of the year\u{201D}", isOn: $isOn)
        Text("Shows the year's most replayed focus song and the runner-up, any time of year (in January, the year just ended). Return plays it in Spotify; ⌘↩ saves it to \u{201C}Songs that kept you going\u{201D} (again takes it off). \u{201C}song of last year\u{201D} and \u{201C}song of 2025\u{201D} work too. Needs \u{201C}Remember what played in each block\u{201D} on (Focus screen).")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

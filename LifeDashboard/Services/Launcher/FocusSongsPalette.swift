import SwiftUI
import AppKit

/// "Songs from that block" in the ⌘K box (28 Nov): after a focus block that played its own music
/// (Music while focusing), type "songs" (or "songs from that block", "songs I went back to", "block songs")
/// and the songs that played twice or more in that block show as rows, most played first:
/// "Song name", with the artist, how many times it played and which block. Return saves the song to
/// "Songs that kept you going" for the block's area, and Return again takes it off (the box stays
/// open so you can save a few). ⌘↩ plays it in Spotify; ⌘K lists Play, Open the Focus screen.
/// With two or more songs not saved yet, a "Save all" row comes last.
/// "songs <words>" narrows the rows by song or artist ("songs bon iver").
/// It uses the same block as the welcome screen's card and the menu bar panel (the last finished
/// block with music, for 12 hours after it ends, never while a block runs), but it lists every song
/// that played twice or more, not just three, and it still answers after × closed those offers,
/// because typing "songs" is asking for them. When there's nothing to offer, one quiet row says why
/// and Return opens the Focus screen.
/// Only while "Remember what played in each block" and the song hearts are on, so it never switches
/// anything on by itself.
///
/// Switch: Settings, Search, "Focus from the search box": "Songs from your last block when you type
/// “songs”" (UserDefaults launcher.focusSongs, on). Nothing new is stored or goes online.
@MainActor
enum FocusSongsPalette {
    static let key = "launcher.focusSongs"
    /// No more than this many song rows.
    static let limit = 8

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    // MARK: Reading what was typed

    /// What was asked: nil when it isn't about songs, otherwise the words left to narrow by
    /// ("" for all of them).
    static func filter(_ query: String) -> String? {
        var text = query.trimmingCharacters(in: .whitespaces).lowercased()
        while text.hasSuffix("?") { text.removeLast() }
        text = text.replacingOccurrences(of: "\u{2019}", with: "'")
        guard text.count >= 4 else { return nil }
        // Whole phrases that ask for the list.
        let phrases = ["songs from that block", "songs from my last block", "songs from the last block",
                       "songs from last block", "songs from the block", "songs i went back to",
                       "songs you went back to", "songs that played twice", "songs i kept playing",
                       "block songs", "last block songs", "songs from that", "songs from"]
        for phrase in phrases {
            if text == phrase { return "" }
            // A phrase being typed: "songs from th", "what pla".
            if text.count >= 6, phrase.hasPrefix(text) { return "" }
        }
        if text == "song" || text == "songs" { return "" }
        // "songs bon iver": the rest narrows the rows.
        if text.hasPrefix("songs ") {
            return String(text.dropFirst("songs ".count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    // MARK: Which block, which songs

    /// The last finished block with music, while it's fresh. Same rules as the welcome screen's card,
    /// without its switch and without its × (typing "songs" asks for them).
    static func block() -> FocusMusicPlayed.Block? {
        let played = FocusMusicPlayed.shared
        guard played.isOn, FocusMusicSaved.shared.isOn, !played.recording,
              !FocusTimer.shared.isActive else { return nil }
        guard let block = played.blocks.first(where: { $0.end != nil && !$0.songs.isEmpty }),
              let end = block.end, Date().timeIntervalSince(end) < WelcomeBlockSongs.freshFor
        else { return nil }
        return block
    }

    /// Every song that played twice or more: most plays first, then the first heard.
    static func repeated(in block: FocusMusicPlayed.Block) -> [WelcomeBlockSongs.Repeated] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        var first: [String: FocusMusicPlayed.Song] = [:]
        for song in block.songs {
            if counts[song.trackID] == nil {
                order.append(song.trackID)
                first[song.trackID] = song
            }
            counts[song.trackID, default: 0] += 1
        }
        let list = order.compactMap { id -> WelcomeBlockSongs.Repeated? in
            guard let plays = counts[id], plays >= WelcomeBlockSongs.fewestPlays, let song = first[id] else { return nil }
            return WelcomeBlockSongs.Repeated(song: song, plays: plays)
        }
        let sorted = Array(list.enumerated()).sorted { a, b in
            if a.element.plays != b.element.plays { return a.element.plays > b.element.plays }
            return a.offset < b.offset
        }
        return sorted.map { $0.element }
    }

    // MARK: Rows for the search box

    static func rows(_ query: String) -> [PaletteCommand] {
        guard isOn, let words = filter(query) else { return [] }
        let played = FocusMusicPlayed.shared
        guard played.isOn, FocusMusicSaved.shared.isOn else {
            return [quietRow("Turn on \u{201C}Remember what played in each block\u{201D}",
                             "Focus screen, \u{201C}Music while focusing\u{201D}: then the songs from each block show here")]
        }
        if played.recording || FocusTimer.shared.isActive {
            return [quietRow("Songs from this block show here after it ends",
                             "The songs that play twice or more, with a heart to save each one")]
        }
        guard let block = block() else {
            return [quietRow("No focus block with music in the last 12 hours",
                             "After a block plays its own music, the songs you went back to show here")]
        }
        var songs = repeated(in: block)
        guard !songs.isEmpty else {
            return [quietRow("No song played twice in your last block",
                             FocusMusicPlayed.describe(block) + "  ·  every song is on the Focus screen")]
        }
        let parts = words.split(separator: " ").map(String.init)
        if !parts.isEmpty {
            songs = songs.filter { item in
                let text = (item.song.name + " " + item.song.artist).lowercased()
                return parts.allSatisfy { text.contains($0) }
            }
            guard !songs.isEmpty else {
                return [quietRow("No song like \u{201C}\(words)\u{201D} played twice in your last block",
                                 FocusMusicPlayed.describe(block))]
            }
        }
        var result = songs.prefix(limit).map { row($0, in: block) }
        let unsaved = songs.filter { !played.isSaved($0.song, in: block) }
        if unsaved.count >= 2 {
            result.append(saveAllRow(unsaved, in: block))
        }
        return result
    }

    /// One song: Return saves it (or takes it off), ⌘↩ plays it.
    private static func row(_ item: WelcomeBlockSongs.Repeated, in block: FocusMusicPlayed.Block) -> PaletteCommand {
        let song = item.song
        let played = FocusMusicPlayed.shared
        let isSaved = played.isSaved(song, in: block)
        let area = FocusMusicSaved.areaName(block.area)
        var subtitle = song.artist.isEmpty ? "" : song.artist + "  ·  "
        subtitle += "played \(item.plays) times  ·  " + FocusMusicPlayed.describe(block)
        let actions = [
            PaletteAction(title: "Play in Spotify", symbol: "play.fill") {
                Task {
                    if !(await SpotifyService.shared.play(uri: song.trackID)) { NSSound.beep() }
                }
            },
            PaletteAction(title: "Open the Focus screen", symbol: "timer") {
                Router.shared.pane = .focus
            }
        ]
        return PaletteCommand(id: "focus.songs.\(song.trackID)",
                              title: song.name,
                              subtitle: subtitle,
                              symbol: isSaved ? "heart.fill" : "heart",
                              group: "Songs from your last block",
                              keywords: "songs block played saved \(song.artist) \(area)",
                              accessory: isSaved ? "Saved for \(area)" : "Played \(item.plays)×",
                              verb: isSaved ? "Take it off \(area)" : "Save for \(area)",
                              actions: actions, keepsOpen: true, remember: false) {
            played.toggleSaved(song, in: block)
        }
    }

    /// Saves every song not saved yet, in one go.
    private static func saveAllRow(_ unsaved: [WelcomeBlockSongs.Repeated], in block: FocusMusicPlayed.Block) -> PaletteCommand {
        let area = FocusMusicSaved.areaName(block.area)
        return PaletteCommand(id: "focus.songs.all",
                              title: "Save all \(unsaved.count) for \(area)",
                              subtitle: "Puts them in \u{201C}Songs that kept you going\u{201D} on the Focus screen",
                              symbol: "heart.circle",
                              group: "Songs from your last block",
                              keywords: "songs block save all",
                              accessory: "Save all", verb: "Save all",
                              keepsOpen: true, remember: false) {
            let played = FocusMusicPlayed.shared
            for item in unsaved where !played.isSaved(item.song, in: block) {
                played.toggleSaved(item.song, in: block)
            }
        }
    }

    /// Nothing to offer: one row saying why. Return opens the Focus screen.
    private static func quietRow(_ title: String, _ subtitle: String) -> PaletteCommand {
        PaletteCommand(id: "focus.songs.none",
                       title: title,
                       subtitle: subtitle,
                       symbol: "music.note.list",
                       group: "Songs from your last block",
                       keywords: "songs block played",
                       accessory: "Focus music", verb: "Open Focus",
                       remember: false) {
            Router.shared.pane = .focus
        }
    }

    /// Song rows go first; the quiet row goes right under the top result, so "songs"+Return still
    /// does what it did before when there's nothing to save. Anything with the same id is left out.
    static func place(_ rows: [PaletteCommand], into found: [PaletteCommand]) -> [PaletteCommand] {
        guard !rows.isEmpty else { return found }
        let ids = Set(rows.map(\.id))
        let rest = found.filter { !ids.contains($0.id) }
        if rows.count == 1, rows[0].id == "focus.songs.none", let top = rest.first {
            return [top] + rows + Array(rest.dropFirst())
        }
        return rows + rest
    }
}

/// The switch in Settings, Search, under "Focus from the search box".
struct FocusSongsPaletteSettings: View {
    @AppStorage(FocusSongsPalette.key) private var isOn = true

    var body: some View {
        Toggle("Songs from your last block when you type \u{201C}songs\u{201D}", isOn: $isOn)
        Text("After a focus block with its own music, type \u{201C}songs\u{201D} to see the songs that played twice or more in it (for 12 hours). Return saves one to \u{201C}Songs that kept you going\u{201D} (again takes it off); ⌘↩ plays it. Add words to narrow them: \u{201C}songs bon iver\u{201D}. Needs \u{201C}Remember what played in each block\u{201D} on (Focus screen).")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

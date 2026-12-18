import SwiftUI

// MARK: - Ask Joey to set an area's music

/// Ask Joey to set an area's music (27 Nov): tell Joey "play my saved songs for Mind blocks", "use
/// lo-fi for Work", "put my Arrival music on Health" or "Mind can go back to the normal music", typed
/// or out loud, and he sets that area's choice in "Different music for each area" (Focus screen,
/// "Music while focusing" panel), exactly as if you'd picked it from the area's Choose menu. He can
/// also say what each area plays ("what music have my areas got?") and put the last change back
/// ("undo that").
///
/// It's Joey's set_area_music tool (Services/AssistantTools.swift). The words are matched in this
/// order: your saved songs for that area, "same as above" (back to the main choice), Arrival music,
/// a Spotify link, one of your own Spotify playlists by name (lo-fi finds "Lofi Beats"), and only
/// then, when you're signed in to Spotify on the Music screen, a playlist search on Spotify (the same
/// search the Music screen uses, without touching its results). It never starts a block; it only
/// plays the music now if you ask him to.
///
/// Switch: Focus screen, "Music while focusing" panel: "Joey can set each area's music"
/// (UserDefaults focusMusic.joeySetsAreas, on). Choices are stored with the others
/// (focusMusic.areas). Tap In untouched.
@MainActor
enum FocusMusicAreasJoey {
    static let key = "focusMusic.joeySetsAreas"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// The last change Joey made, so "undo that" can put it back. Only kept while the app runs.
    private static var lastChange: (area: LifeArea, before: FocusMusicAreas.Choice?)?

    /// Keeps a change made elsewhere by Joey (“use my saved songs for this block”,
    /// Services/FocusMusicBlockOfferJoey.swift), so “undo that” puts it back too.
    static func remember(_ area: LifeArea, before: FocusMusicAreas.Choice?) {
        lastChange = (area, before)
    }

    // MARK: Joey's set_area_music tool

    static func run(action: String, area areaName: String, music words: String, playNow: Bool) async -> String {
        guard isOn else {
            return "Joey setting each area's music is switched off (Focus screen, \u{201C}Music while focusing\u{201D} panel). The user can pick it there with Choose on the area."
        }
        switch action {
        case "list": return list()
        case "undo": return undo()
        default: break
        }

        guard let area = LifeArea(rawValue: areaName.lowercased()) ?? FocusTimer.shared.area else {
            return "Which area? Ask the user which life area this music is for (\(LifeArea.allCases.map(\.title).joined(separator: ", ")))."
        }
        let areas = FocusMusicAreas.shared
        let before = areas.choices[area]
        let phrase = words.trimmingCharacters(in: .whitespacesAndNewlines)

        var note = ""
        if action == "clear" || means(phrase, any: ["same as above", "same as the rest", "music above", "main music", "normal music", "usual music"])
            || ["none", "nothing", "reset", "clear", "main", "normal", "usual", "default"].contains(plain(phrase)) {
            guard before != nil else {
                return "\(area.title) already plays the main music for focus blocks (\(mainName())). Say so in one short sentence."
            }
            areas.clear(area)
            lastChange = (area, before)
            return finish(area, before: before, saying: "\(area.title) now plays the same music as the rest (\(mainName())).", playNow: false)
        } else if means(phrase, any: ["saved", "kept me going", "my songs", "my mix", "hearted", "favourite songs", "favorite songs"]) {
            areas.useSavedSongs(for: area)
            let count = FocusMusicSaved.shared.list(for: area).count
            if count == 0 {
                note = " No \(area.title) songs are saved yet, so its blocks play the main music until the user hearts some on the \u{201C}Playing for this block\u{201D} line or tells you \u{201C}remember this song\u{201D}."
            } else {
                note = " That's \(count) saved song\(count == 1 ? "" : "s"), played one after another."
            }
        } else if means(phrase, any: ["arrival"]) {
            let arrival = ArrivalMusic.shared
            guard !arrival.uri.isEmpty else {
                return "No Arrival music is chosen yet (Tap In screen, \u{201C}Arrival music\u{201D}), so there's nothing to copy. Ask what they'd like instead."
            }
            areas.set(area, uri: arrival.uri, name: arrival.name)
        } else if ArrivalMusic.address(from: phrase) != nil {
            areas.useLink(phrase, for: area)
        } else if phrase.isEmpty {
            return "Ask the user what \(area.title) blocks should play: one of their playlists, their saved \(area.title) songs, Arrival music, or the same as the rest."
        } else if let found = await findPlaylist(phrase) {
            areas.set(area, uri: found.uri, name: found.name)
            note = found.note
        } else {
            return notFound(phrase, area: area)
        }

        lastChange = (area, before)
        let now = FocusMusicAreas.label(for: areas.choices[area], area: area)
        return finish(area, before: before, saying: "\(area.title) focus blocks will now play \(now).\(note)", playNow: playNow)
    }

    // MARK: Pieces

    /// The reply after a change, with anything that stops it being heard.
    private static func finish(_ area: LifeArea, before: FocusMusicAreas.Choice?, saying text: String, playNow: Bool) -> String {
        var lines = [text]
        let areas = FocusMusicAreas.shared
        let music = FocusMusic.shared
        if !areas.isOn {
            // Asking for an area's music means wanting it used, so this switch (only this one) goes on.
            areas.isOn = true
            lines.append("\u{201C}Different music for each area\u{201D} was off, so it's switched on now.")
        }
        if !music.isOn {
            lines.append("But Music while focusing itself is switched off, so blocks don't start music yet: it's the switch at the top right of the Focus screen's \u{201C}Music while focusing\u{201D} panel. Mention this.")
        }
        lines.append("Before, \(area.title) played \(FocusMusicAreas.label(for: before, area: area)). \u{201C}Undo that\u{201D} puts it back.")
        if playNow, music.isOn, areas.choices[area] != nil {
            Task { await music.tryArea(area) }
            lines.append("Playing it now in Spotify.")
        } else if music.startedByUs, music.playingArea == area {
            lines.append("The running block's music isn't changed; this is for the next \(area.title) block (or say \u{201C}play it now\u{201D}).")
        }
        lines.append("Confirm in one short sentence.")
        return lines.joined(separator: " ")
    }

    private static func list() -> String {
        let areas = FocusMusicAreas.shared
        var lines = ["Music while focusing is \(FocusMusic.shared.isOn ? "on" : "off"); different music for each area is \(areas.isOn ? "on" : "off"). The main music is \(mainName())."]
        for area in LifeArea.allCases {
            lines.append("- \(area.title): \(FocusMusicAreas.label(for: areas.choices[area], area: area))")
        }
        lines.append("Answer briefly, naming only the areas with their own music unless asked for all.")
        return lines.joined(separator: "\n")
    }

    private static func undo() -> String {
        guard let change = lastChange else {
            return "There's no area music change from you to undo this session. The user can pick it on the Focus screen, \u{201C}Music while focusing\u{201D}."
        }
        let areas = FocusMusicAreas.shared
        if let before = change.before {
            areas.set(change.area, uri: before.uri, name: before.name)
        } else {
            areas.clear(change.area)
        }
        lastChange = nil
        return "Put \(change.area.title) back to \(FocusMusicAreas.label(for: change.before, area: change.area)). Confirm in one short sentence."
    }

    private static func mainName() -> String {
        let music = FocusMusic.shared
        return music.uri.isEmpty ? "whatever Spotify last played" : music.name
    }

    private static func notFound(_ phrase: String, area: LifeArea) -> String {
        let web = SpotifyWeb.shared
        var text = "Couldn't find a playlist matching \u{201C}\(phrase)\u{201D}"
        if web.isSignedIn {
            text += " in the user's playlists or on Spotify."
        } else {
            text += " among the playlists Life Dashboard knows. Spotify isn't signed in on the Music screen, so it can't search Spotify or read their playlists; a Spotify link works though."
        }
        let names = web.playlists.prefix(8).map(\.name)
        if !names.isEmpty { text += " Some of their playlists: \(names.joined(separator: ", "))." }
        return text + " Nothing was changed for \(area.title). Ask which one they meant."
    }

    /// True when the words contain one of these phrases.
    private static func means(_ text: String, any phrases: [String]) -> Bool {
        let lower = text.lowercased()
        return phrases.contains { lower.contains($0) }
    }

    /// Letters and digits only, so "Lo-Fi" and "lofi" match.
    private static func plain(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// One of the user's own playlists by name, or else a playlist search on Spotify.
    private static func findPlaylist(_ phrase: String) async -> (uri: String, name: String, note: String)? {
        let web = SpotifyWeb.shared
        if web.isSignedIn, web.playlists.isEmpty { await web.loadAll() }
        // "lo-fi playlist", "my lofi one" → "lofi".
        var cleaned = phrase.lowercased()
        for filler in ["playlist", "my ", "the ", " one", "music", "songs"] {
            cleaned = cleaned.replacingOccurrences(of: filler, with: " ")
        }
        let needle = plain(cleaned)
        guard !needle.isEmpty else { return nil }

        let own = web.playlists
        let hit = own.first { plain($0.name) == needle }
            ?? own.first { plain($0.name).contains(needle) }
            ?? own.first { needle.count >= 4 && plain($0.name).count >= 3 && needle.contains(plain($0.name)) }
        if let hit {
            let others = own.filter { $0.uri != hit.uri && plain($0.name).contains(needle) }.prefix(3).map(\.name)
            let note = others.isEmpty ? "" : " Other playlists that also match: \(others.joined(separator: ", ")); offer to swap if they meant one of those."
            return (hit.uri, hit.name, note)
        }

        guard web.isSignedIn else { return nil }
        let found = await web.findPlaylists(cleaned.trimmingCharacters(in: .whitespaces))
        guard let first = found.first else { return nil }
        let by = first.owner.isEmpty ? "" : " by \(first.owner)"
        let more = found.dropFirst().prefix(2).map(\.name)
        var note = " It's not one of their own playlists: it's \u{201C}\(first.name)\u{201D}\(by), found by searching Spotify. Say that."
        if !more.isEmpty { note += " Other results: \(more.joined(separator: ", "))." }
        return (first.uri, first.name, note)
    }
}

/// The switch, inside the Focus screen's "Music while focusing" panel.
struct FocusMusicAreasJoeySettings: View {
    @AppStorage(FocusMusicAreasJoey.key) private var isOn = true

    var body: some View {
        Toggle("Joey can set each area's music", isOn: $isOn)
            .help("Tell Joey \u{201C}play my saved songs for Mind blocks\u{201D} or \u{201C}use lo-fi for Work\u{201D} and he picks it for that area, as if you'd used Choose")
    }
}

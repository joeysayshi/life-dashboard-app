import SwiftUI

// MARK: - Saved songs as an area's music

/// "Your saved songs" as an area's music (27 Nov): in "Different music for each area" (Focus screen,
/// "Music while focusing"), an area's Choose menu can pick that area's own saved songs ("Songs that
/// kept you going") instead of a Spotify playlist. A focus block on that area then starts its
/// saved-song mix by itself (FocusMusicMix), and pausing or ending the block pauses or stops the mix
/// the same way it would a playlist. An area with no songs saved yet plays the music above instead,
/// until you save some. Picking "Same as the music above" or another playlist switches it off again.
///
/// It's stored like any other area choice (UserDefaults focusMusic.areas), with a stand-in address
/// that is never sent to Spotify. Nothing new goes online; the mix drives the Spotify app on this Mac.
extension FocusMusicAreas {
    /// The stand-in address meaning "this area's saved songs". Only Life Dashboard reads it.
    static let savedSongsURI = "lifedashboard:saved-songs"

    static func isSavedSongs(_ uri: String) -> Bool { uri == savedSongsURI }

    /// "Your saved Mind songs", for the "Playing for this block" lines and Joey.
    static func savedSongsName(for area: LifeArea) -> String { "Your saved \(area.title) songs" }

    /// Plays this area's saved songs for its focus blocks.
    func useSavedSongs(for area: LifeArea) {
        set(area, uri: Self.savedSongsURI, name: Self.savedSongsName(for: area))
    }

    /// True when this area is set to play its saved songs.
    func playsSavedSongs(_ area: LifeArea) -> Bool {
        guard let choice = choices[area] else { return false }
        return Self.isSavedSongs(choice.uri)
    }

    /// What an area's row says it plays.
    static func label(for choice: Choice?, area: LifeArea) -> String {
        guard let choice else { return "Same as above" }
        guard isSavedSongs(choice.uri) else { return choice.name }
        let count = FocusMusicSaved.shared.list(for: area).count
        if count == 0 { return "Your saved songs (none yet, so the music above)" }
        return count == 1 ? "Your 1 saved song" : "Your \(count) saved songs"
    }

    /// The menu item's words for an area.
    static func menuLabel(for area: LifeArea) -> String {
        let count = FocusMusicSaved.shared.list(for: area).count
        if count == 0 { return "Your saved \(area.title) songs (none saved yet)" }
        return "Your saved \(area.title) songs (\(count))"
    }
}

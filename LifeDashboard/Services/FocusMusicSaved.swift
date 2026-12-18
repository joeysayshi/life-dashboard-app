import SwiftUI

// MARK: - Songs that kept you going

/// Songs that kept you going (27 Nov): while a focus block plays its own music (Music while
/// focusing, Services/FocusMusic.swift), a heart on the "Playing for this block" line (under the
/// Focus screen's timer, in the menu bar panel and on the welcome screen) saves the song Spotify is
/// playing to a short list for the block's area. Tap the heart again to take it off. You can also
/// tell Joey "remember this song" or ask "what songs kept me going in Mind blocks?" (his focus_music
/// tool, actions save and saved). The lists show on the Focus screen, "Songs that kept you going",
/// under "Music while focusing", with a play button and a remove button on each song.
///
/// The song is asked of the Spotify app on this Mac through AppleScript, so it works even when
/// Spotify isn't connected on the Music screen. Keeps the newest 25 songs per area.
/// Mac-only, in UserDefaults: focusMusic.hearts (the heart is shown, on) and focusMusic.saved
/// (the songs). Nothing new goes online; Tap In untouched.
@MainActor
final class FocusMusicSaved: ObservableObject {
    static let shared = FocusMusicSaved()

    /// One saved song.
    struct Song: Codable, Identifiable, Equatable {
        var id: UUID
        /// Spotify's address for the song (spotify:track:…), used to play it again.
        var trackID: String
        var name: String
        var artist: String
        /// The focus area it kept you going in (nil for a block with no area).
        var area: LifeArea?
        /// The block's name when it was saved ("essay"), if it had one.
        var blockName: String
        var savedAt: Date
    }

    /// What Spotify is playing right now.
    struct Track { var id: String; var name: String; var artist: String }

    /// How many songs each area keeps (the oldest goes when a new one is saved past this).
    static let perArea = 25

    private enum K {
        static let on = "focusMusic.hearts"
        static let songs = "focusMusic.saved"
    }

    /// Show the heart on the "Playing for this block" lines.
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on) } }
    @Published private(set) var songs: [Song] = []
    /// What happened last, in a few words, for the panel's footer.
    @Published private(set) var last: String?
    /// When `last` was written, so the panel's footer shows whichever note is newer (this or the mix's).
    @Published private(set) var lastAt = Date.distantPast
    /// The song Spotify was on when we last asked, so the heart can show filled even when Spotify
    /// isn't connected on the Music screen.
    @Published private(set) var seenTrackID = ""
    @Published private(set) var isBusy = false

    private let defaults = UserDefaults.standard
    private let separator = "\u{1F}"

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [K.on: true])
        isOn = d.bool(forKey: K.on)
        if let data = d.data(forKey: K.songs),
           let saved = try? JSONDecoder().decode([Song].self, from: data) {
            songs = saved
        }
    }

    // MARK: Reading

    /// The area a song saved now counts for: the block's area, or the area whose music is playing.
    var currentArea: LifeArea? { FocusTimer.shared.area ?? FocusMusic.shared.playingArea }

    func isSaved(_ trackID: String, area: LifeArea?) -> Bool {
        !trackID.isEmpty && songs.contains { $0.trackID == trackID && $0.area == area }
    }

    /// One area's songs, newest first.
    func list(for area: LifeArea?) -> [Song] { songs.filter { $0.area == area } }

    /// The areas that have songs, in the usual area order, with "no area" last.
    var areasWithSongs: [LifeArea?] {
        let all: [LifeArea?] = LifeArea.allCases.map { Optional($0) } + [nil]
        return all.filter { area in songs.contains { $0.area == area } }
    }

    static func areaName(_ area: LifeArea?) -> String { area?.title ?? "blocks with no area" }

    /// Asks the Spotify app which song is playing. Nil if it isn't open, is stopped, or it's an ad
    /// or a local file (those can't be played again from a link).
    func currentTrack() async -> Track? {
        guard MacActions.isRunning("Spotify") else { return nil }
        let sep = Shell.quoted(separator)
        let script = """
        tell application "Spotify"
            if (player state as string) is "stopped" then return ""
            set t to current track
            return (id of t) & \(sep) & (name of t) & \(sep) & (artist of t)
        end tell
        """
        let result = await Shell.appleScript(script, timeout: 8)
        guard result.ok else { return nil }
        let parts = result.text.components(separatedBy: separator)
        guard parts.count >= 3, parts[0].hasPrefix("spotify:track:") else { return nil }
        if seenTrackID != parts[0] { seenTrackID = parts[0] }
        return Track(id: parts[0], name: parts[1], artist: parts[2])
    }

    // MARK: Saving

    /// The heart: saves the song playing now for the block's area, or takes it off if it's already there.
    @discardableResult
    func toggleCurrent() async -> String {
        guard !isBusy else { return "" }
        isBusy = true
        defer { isBusy = false }
        guard let track = await currentTrack() else {
            return note("Couldn't tell which song Spotify is playing, so nothing was saved.")
        }
        let area = currentArea
        if let index = songs.firstIndex(where: { $0.trackID == track.id && $0.area == area }) {
            songs.remove(at: index)
            save()
            return note("Took \u{201C}\(track.name)\u{201D} off \(Self.areaName(area)).")
        }
        add(track, area: area)
        return note("Saved \u{201C}\(track.name)\u{201D} for \(Self.areaName(area)).")
    }

    /// Saves the song playing now (never takes it off). For Joey.
    func saveCurrent(area given: LifeArea?) async -> (track: Track, area: LifeArea?, already: Bool)? {
        guard let track = await currentTrack() else { return nil }
        let area = given ?? currentArea
        if isSaved(track.id, area: area) { return (track, area, true) }
        add(track, area: area)
        note("Joey saved \u{201C}\(track.name)\u{201D} for \(Self.areaName(area)).")
        return (track, area, false)
    }

    func remove(_ song: Song) {
        songs.removeAll { $0.id == song.id }
        save()
        note("Took \u{201C}\(song.name)\u{201D} off \(Self.areaName(song.area)).")
    }

    /// Plays a saved song in Spotify.
    func play(_ song: Song) async {
        if await SpotifyService.shared.play(uri: song.trackID) {
            note("Playing \u{201C}\(song.name)\u{201D}.")
        } else {
            note(SpotifyService.shared.problem ?? "Spotify didn't play \u{201C}\(song.name)\u{201D}.")
        }
    }

    /// Saves a song that played earlier in a block (Services/FocusMusicPlayed.swift: its heart and
    /// Joey's “save the second one”). False if it was already saved for that area.
    @discardableResult
    func savePlayed(trackID: String, name: String, artist: String, area: LifeArea?, blockName: String) -> Bool {
        guard !trackID.isEmpty, !isSaved(trackID, area: area) else { return false }
        add(Track(id: trackID, name: name, artist: artist), area: area, blockName: blockName)
        note("Saved \u{201C}\(name)\u{201D} for \(Self.areaName(area)).")
        return true
    }

    private func add(_ track: Track, area: LifeArea?, blockName: String? = nil) {
        let block = blockName ?? FocusTimer.shared.label.trimmingCharacters(in: .whitespacesAndNewlines)
        songs.insert(Song(id: UUID(), trackID: track.id, name: track.name, artist: track.artist,
                          area: area, blockName: block, savedAt: Date()), at: 0)
        // A short list: only the newest few per area are kept.
        var kept = 0
        songs.removeAll { song in
            guard song.area == area else { return false }
            kept += 1
            return kept > Self.perArea
        }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(songs) { defaults.set(data, forKey: K.songs) }
    }

    @discardableResult
    private func note(_ text: String) -> String {
        last = text
        lastAt = Date()
        return text
    }

    // MARK: Joey (focus_music, actions save and saved)

    /// Joey's answer for "remember this song" (save) and "what songs kept me going?" (saved).
    /// Nil for the other focus_music actions.
    func joey(action: String, area areaText: String) async -> String? {
        let area = Self.area(from: areaText)
        switch action {
        case "save":
            guard isOn else {
                return "Saving songs is switched off (Focus screen, \u{201C}Songs that kept you going\u{201D}, the switch at its top right). Say so in one short sentence."
            }
            guard let result = await saveCurrent(area: area) else {
                return "Couldn't tell which song Spotify is playing (it may be closed, stopped, or playing an ad), so nothing was saved. Say so in one short sentence."
            }
            let song = "\u{201C}\(result.track.name)\u{201D}" + (result.track.artist.isEmpty ? "" : " by \(result.track.artist)")
            if result.already {
                return "\(song) was already saved for \(Self.areaName(result.area)). Say so in one short sentence."
            }
            let count = list(for: result.area).count
            return "Saved \(song) to the songs that kept the user going in \(Self.areaName(result.area)) (\(count) saved there now; they're on the Focus screen under \u{201C}Songs that kept you going\u{201D}). Confirm in one short sentence."
        case "saved":
            let areas: [LifeArea?] = areaText.isEmpty ? areasWithSongs : [area]
            let lines = areas.compactMap { a -> String? in
                let found = list(for: a)
                guard !found.isEmpty else { return nil }
                let names = found.prefix(10).map { song -> String in
                    var text = "\u{201C}\(song.name)\u{201D}"
                    if !song.artist.isEmpty { text += " by \(song.artist)" }
                    text += " (saved \(song.savedAt.formatted(.dateTime.day().month(.abbreviated)))"
                    if !song.blockName.isEmpty { text += ", block \u{201C}\(song.blockName)\u{201D}" }
                    return text + ")"
                }
                let more = found.count > 10 ? " and \(found.count - 10) more" : ""
                return "\(a?.title ?? "No area"): " + names.joined(separator: "; ") + more + "."
            }
            if lines.isEmpty {
                let which = areaText.isEmpty ? "" : " for \(Self.areaName(area))"
                return "No songs saved\(which) yet. While a focus block plays its own music, the heart on the \u{201C}Playing for this block\u{201D} line (or telling Joey \u{201C}remember this song\u{201D}) saves the song for the block's area. Say so briefly."
            }
            return "Songs the user saved as keeping them going while focusing, newest first. " + lines.joined(separator: " ")
                + " Answer briefly; offer to play one with the spotify tool if they'd like."
        default:
            return nil
        }
    }

    /// "mind", "Mind", "Mind blocks" → .mind. Empty or unknown → nil.
    private static func area(from text: String) -> LifeArea? {
        let word = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return nil }
        return LifeArea.allCases.first { word == $0.rawValue || word.hasPrefix($0.rawValue) || word.contains($0.title.lowercased()) }
    }
}

// MARK: - The heart

/// The heart on a "Playing for this block" line. Filled when the song playing is saved for the
/// block's area. Shows nothing while the heart is switched off.
@MainActor
struct FocusMusicSaveHeart: View {
    /// The menu bar panel's smaller, borderless buttons.
    var compact = false
    @ObservedObject private var saved = FocusMusicSaved.shared
    @ObservedObject private var spotify = SpotifyService.shared
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var music = FocusMusic.shared

    private var trackID: String { spotify.now?.trackID ?? saved.seenTrackID }
    private var isSaved: Bool { saved.isSaved(trackID, area: timer.area ?? music.playingArea) }

    var body: some View {
        if saved.isOn {
            if compact {
                heart.buttonStyle(.borderless)
            } else {
                heart.buttonStyle(.bordered)
            }
        }
    }

    private var heart: some View {
        Button {
            Task { await saved.toggleCurrent() }
        } label: {
            Image(systemName: isSaved ? "heart.fill" : "heart")
                .font(compact ? Font.body : Font.callout)
                .foregroundStyle(isSaved ? Color.pink : Color.primary)
                .frame(width: compact ? 22 : 26, height: compact ? 18 : 20)
        }
        .disabled(saved.isBusy)
        .help(isSaved ? "Saved for \(FocusMusicSaved.areaName(timer.area ?? music.playingArea)). Click to take it off."
              : "Save this song: it kept you going in \(FocusMusicSaved.areaName(timer.area ?? music.playingArea))")
        .accessibilityLabel(isSaved ? "Saved song, remove" : "Save this song")
        .animation(.easeOut(duration: 0.2), value: isSaved)
        // Without the Music screen's Spotify connection there's no song name to go on, so it asks
        // Spotify itself now and then, so the heart fills for a song that's already saved.
        .task {
            while !Task.isCancelled {
                if spotify.now == nil { _ = await saved.currentTrack() }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }
}

// MARK: - Focus screen

/// "Songs that kept you going" on the Focus screen, under "Music while focusing": the saved songs
/// grouped by area, each with play and remove. Shown while Music while focusing is on, or once
/// there are songs saved.
struct FocusMusicSavedPanel: View {
    @ObservedObject private var saved = FocusMusicSaved.shared
    @ObservedObject private var music = FocusMusic.shared
    @ObservedObject private var mix = FocusMusicMix.shared
    @State private var expanded: Set<String> = []
    @State private var playing: UUID?

    var body: some View {
        if music.isOn || !saved.songs.isEmpty {
            Panel("Songs that kept you going") {
                HStack(spacing: 8) {
                    // Play an area's songs as a mix (Services/FocusMusicMix.swift).
                    if !saved.songs.isEmpty { FocusMusicMixSettings() }
                    Toggle("Heart button", isOn: $saved.isOn)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .help("Show a heart on the \u{201C}Playing for this block\u{201D} line, to save the song for the block's area")
                }
            } content: {
                VStack(alignment: .leading, spacing: 12) {
                    FocusMusicMixBar()
                    // What played in the last block, with a heart to save each (Services/FocusMusicPlayed.swift).
                    FocusMusicPlayedSection()
                    if saved.songs.isEmpty {
                        Text(saved.isOn
                             ? "While a focus block plays its own music, click the heart on the \u{201C}Playing for this block\u{201D} line (under the timer, in the menu bar panel or on the welcome screen), or tell Joey \u{201C}remember this song\u{201D}, to save the song here for the block's area."
                             : "The heart is switched off. Switch it on at the top right to save songs from the \u{201C}Playing for this block\u{201D} line.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(saved.areasWithSongs, id: \.self) { area in
                            group(area)
                        }
                    }
                    // The songs that played most across this week's blocks (Services/FocusMusicWeekly.swift).
                    FocusMusicWeeklySection()
                    Text((mix.lastAt > saved.lastAt ? mix.last : saved.last) ?? "Keeps the newest \(FocusMusicSaved.perArea) songs per area. Saved on this Mac only.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func group(_ area: LifeArea?) -> some View {
        let list = saved.list(for: area)
        let key = area?.rawValue ?? "none"
        let open = expanded.contains(key)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(area?.color ?? Color.secondary).frame(width: 8, height: 8)
                Text(area?.title ?? "No area")
                    .font(.subheadline.weight(.semibold))
                Text("\(list.count)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                FocusMusicMixButton(area: area)
                if list.count > 4 {
                    Button(open ? "Show fewer" : "Show all \(list.count)") {
                        if open { expanded.remove(key) } else { expanded.insert(key) }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
            ForEach(open ? list : Array(list.prefix(4))) { song in
                row(song)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }

    private func row(_ song: FocusMusicSaved.Song) -> some View {
        HStack(spacing: 10) {
            // The song the mix is on shows a speaker instead of the heart.
            let inMix = mix.current?.id == song.id
            Image(systemName: inMix ? "speaker.wave.2.fill" : "heart.fill")
                .font(.caption)
                .foregroundStyle(inMix ? (song.area?.color ?? Color.secondary) : Color.pink)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(detail(song))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            Button {
                playing = song.id
                Task {
                    await saved.play(song)
                    playing = nil
                }
            } label: {
                if playing == song.id {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "play.fill")
                }
            }
            .buttonStyle(.borderless)
            .disabled(playing != nil)
            .help("Play \u{201C}\(song.name)\u{201D} in Spotify")
            Button {
                saved.remove(song)
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Take it off the list")
        }
        .frame(minHeight: 26)
    }

    private func detail(_ song: FocusMusicSaved.Song) -> String {
        var parts: [String] = []
        if !song.artist.isEmpty { parts.append(song.artist) }
        parts.append(song.savedAt.formatted(.dateTime.day().month(.abbreviated)))
        if !song.blockName.isEmpty { parts.append("\u{201C}\(song.blockName)\u{201D}") }
        return parts.joined(separator: " · ")
    }
}

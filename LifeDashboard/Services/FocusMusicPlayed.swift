import SwiftUI
import AppKit
import Combine

// MARK: - What played in that block

/// What played in that block (28 Nov): while a focus block plays its own music (Music while
/// focusing, Services/FocusMusic.swift), the songs Spotify plays are written down, from the block's
/// start to its end. Afterwards you can ask Joey "what played in that block?" and he lists them with
/// numbers, and "save the second one" (or "save them all") puts them in "Songs that kept you going"
/// for the block's area (Services/FocusMusicSaved.swift). It's Joey's focus_music tool, actions
/// played and save_played (Services/AssistantTools.swift), and he gets one line about the last
/// block in his picture of the day for a few hours after it ends, so "that block" makes sense.
///
/// The same list shows on the Focus screen, at the top of "Songs that kept you going": "Played in
/// your last block", each song with play and a heart to save it, and a menu for earlier blocks.
///
/// Songs are noticed from Spotify's own "song changed" notice on this Mac, with a quiet check of the
/// Spotify app through AppleScript every half minute as a fallback, so it works even when Spotify
/// isn't connected on the Music screen. Only while the block's music is ours and not paused. Keeps
/// the last 400 blocks. Mac-only, in UserDefaults: focusMusic.playedOn (the switch, on; Focus screen,
/// "Music while focusing" panel, "Remember what played in each block") and focusMusic.playedBlocks
/// (the lists). Nothing new goes online; Tap In untouched.
@MainActor
final class FocusMusicPlayed: ObservableObject {
    static let shared = FocusMusicPlayed()

    /// One song that played during a block.
    struct Song: Codable, Identifiable, Equatable {
        var id: UUID
        /// Spotify's address for the song (spotify:track:…), used to play it again or save it.
        var trackID: String
        var name: String
        var artist: String
        /// When it started playing.
        var at: Date
    }

    /// One focus block that played its own music.
    struct Block: Codable, Identifiable, Equatable {
        var id: UUID
        var start: Date
        /// Nil while the block's music is still playing.
        var end: Date?
        /// The block's name ("essay"), if it had one.
        var name: String
        var area: LifeArea?
        /// What started for it ("Lo-fi beats").
        var music: String
        var songs: [Song]
    }

    static let key = "focusMusic.playedOn"
    private static let blocksKey = "focusMusic.playedBlocks"
    /// How many blocks are kept, and how many songs per block. Raised from 12 to 30 on 28 Nov so a
    /// whole week's blocks fit for "Most replayed this week" (Services/FocusMusicWeekly.swift), and
    /// from 30 to 100 on 28 Nov so a whole month fits for the monthly "On repeat" tile
    /// (Views/MonthlyOnRepeat.swift), and from 100 to 400 on 28 Nov so most of a year fits for the
    /// yearly "On repeat" tile (Views/YearlyOnRepeat.swift).
    static let keepBlocks = 400
    static let keepSongs = 80

    /// Write down what plays in each block.
    @Published var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: Self.key)
            if !isOn { close() }
        }
    }
    /// Newest first. While `recording`, the first one is the running block.
    @Published private(set) var blocks: [Block] = []
    @Published private(set) var recording = false

    private let defaults = UserDefaults.standard
    private var watching: AnyCancellable?
    private var checker: Task<Void, Never>?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [Self.key: true])
        isOn = d.bool(forKey: Self.key)
        if let data = d.data(forKey: Self.blocksKey),
           let saved = try? JSONDecoder().decode([Block].self, from: data) {
            blocks = saved
        }
        // A block left open when the app quit (an update mid-block) ends at its last song.
        if let first = blocks.first, first.end == nil {
            blocks[0].end = first.songs.last?.at ?? first.start
            save()
        }

        // Follows Music while focusing (only read): its music starting and stopping for a block.
        watching = FocusMusic.shared.$startedByUs
            .removeDuplicates()
            .sink { on in
                Task { @MainActor in FocusMusicPlayed.shared.musicChanged(on) }
            }

        // Spotify's own notice when the song or play state changes. The details are read here,
        // on the main queue, and handed over as plain text.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main
        ) { note in
            let info = note.userInfo ?? [:]
            let state = info["Player State"] as? String ?? ""
            let id = info["Track ID"] as? String ?? ""
            let name = info["Name"] as? String ?? ""
            let artist = info["Artist"] as? String ?? ""
            Task { @MainActor in
                FocusMusicPlayed.shared.spotifyChanged(state: state, id: id, name: name, artist: artist)
            }
        }
    }

    // MARK: Recording

    /// True while the block's own music is playing (not paused with the block or by hand).
    private var musicIsOurs: Bool {
        let music = FocusMusic.shared
        return music.startedByUs && !music.heldByHand && !music.pausedByUs
    }

    private func musicChanged(_ on: Bool) {
        if on {
            guard isOn, !recording else { return }
            let timer = FocusTimer.shared
            let music = FocusMusic.shared
            blocks.insert(Block(id: UUID(), start: Date(), end: nil,
                                name: timer.label.trimmingCharacters(in: .whitespacesAndNewlines),
                                area: timer.area ?? music.playingArea, music: music.playingName, songs: []),
                          at: 0)
            if blocks.count > Self.keepBlocks { blocks.removeLast(blocks.count - Self.keepBlocks) }
            recording = true
            save()
            // The first song may have started before this was listening, and the notice can be
            // missed, so the Spotify app is asked now and then while the block runs.
            checker?.cancel()
            checker = Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                while !Task.isCancelled, FocusMusicPlayed.shared.recording {
                    await FocusMusicPlayed.shared.checkSpotify()
                    try? await Task.sleep(for: .seconds(30))
                }
            }
        } else {
            close()
        }
    }

    /// The block's music is over: the block is closed, or dropped if nothing was heard.
    private func close() {
        checker?.cancel()
        checker = nil
        guard recording else { return }
        recording = false
        guard !blocks.isEmpty else { return }
        blocks[0].end = Date()
        if blocks[0].songs.isEmpty { blocks.removeFirst() }
        save()
    }

    private func spotifyChanged(state: String, id: String, name: String, artist: String) {
        guard recording, musicIsOurs, state == "Playing" else { return }
        if id.isEmpty || name.isEmpty {
            Task { await checkSpotify() }
        } else {
            add(id: id, name: name, artist: artist)
        }
    }

    /// Asks the Spotify app which song is on (the same question the heart asks).
    private func checkSpotify() async {
        guard recording, musicIsOurs else { return }
        if let now = SpotifyService.shared.now, SpotifyService.shared.status == .active, !now.isPlaying { return }
        guard let track = await FocusMusicSaved.shared.currentTrack() else { return }
        guard recording, musicIsOurs else { return }
        add(id: track.id, name: track.name, artist: track.artist)
    }

    private func add(id: String, name: String, artist: String) {
        // Ads and local files can't be played again or saved.
        guard !blocks.isEmpty, id.hasPrefix("spotify:track:") else { return }
        // The same song still playing isn't a new one.
        guard blocks[0].songs.last?.trackID != id else { return }
        blocks[0].songs.append(Song(id: UUID(), trackID: id, name: name, artist: artist, at: Date()))
        if blocks[0].songs.count > Self.keepSongs { blocks[0].songs.removeFirst() }
        // An area or name picked after the block started still counts.
        let timer = FocusTimer.shared
        if let area = timer.area ?? FocusMusic.shared.playingArea { blocks[0].area = area }
        let label = timer.label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !label.isEmpty { blocks[0].name = label }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(blocks) { defaults.set(data, forKey: Self.blocksKey) }
    }

    // MARK: Saving to "Songs that kept you going"

    func isSaved(_ song: Song, in block: Block) -> Bool {
        FocusMusicSaved.shared.isSaved(song.trackID, area: block.area)
    }

    /// The heart on a played song: saves it for the block's area, or takes it off.
    func toggleSaved(_ song: Song, in block: Block) {
        let saved = FocusMusicSaved.shared
        if let existing = saved.songs.first(where: { $0.trackID == song.trackID && $0.area == block.area }) {
            saved.remove(existing)
        } else {
            saved.savePlayed(trackID: song.trackID, name: song.name, artist: song.artist,
                             area: block.area, blockName: block.name)
        }
    }

    // MARK: Words

    /// "“essay” (Mind), 2:10 to 2:55 pm today"
    static func describe(_ block: Block) -> String {
        var text = block.name.isEmpty ? "A block with no name" : "\u{201C}\(block.name)\u{201D}"
        if let area = block.area { text += " (\(area.title))" }
        let start = block.start.formatted(date: .omitted, time: .shortened)
        if let end = block.end {
            text += ", \(start) to \(end.formatted(date: .omitted, time: .shortened))"
        } else {
            text += ", since \(start)"
        }
        if Calendar.current.isDateInToday(block.start) {
            text += " today"
        } else if Calendar.current.isDateInYesterday(block.start) {
            text += " yesterday"
        } else {
            text += " on \(block.start.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))"
        }
        return text
    }

    // MARK: Joey (focus_music, actions played and save_played)

    /// Joey's answer for "what played in that block?" (played) and "save the second one"
    /// (save_played). Nil for the other focus_music actions.
    /// number: the song's number in the list (0 = all of them). which: 1 = the last block, 2 = the one before…
    func joey(action: String, number: Int?, which: Int?, area areaText: String) -> String? {
        guard action == "played" || action == "save_played" else { return nil }
        guard isOn else {
            return "Remembering what played in each block is switched off (Focus screen, \u{201C}Music while focusing\u{201D} panel, \u{201C}Remember what played in each block\u{201D}). Say so in one short sentence."
        }
        let index = max(1, which ?? 1) - 1
        guard index < blocks.count else {
            if blocks.isEmpty {
                return "No focus block with its own music has been written down yet. Once Music while focusing plays for a block, the songs it plays are remembered so you can ask afterwards. Say so briefly."
            }
            return "Only \(blocks.count) block\(blocks.count == 1 ? "" : "s") with their own music are remembered. Say so briefly."
        }
        let block = blocks[index]
        let running = index == 0 && recording
        let areaName = FocusMusicSaved.areaName(block.area)

        if action == "played" {
            guard !block.songs.isEmpty else {
                return "No songs were noticed in that block yet (\(Self.describe(block))). Say so briefly."
            }
            let lines = block.songs.enumerated().map { offset, song -> String in
                var text = "\(offset + 1). \u{201C}\(song.name)\u{201D}"
                if !song.artist.isEmpty { text += " by \(song.artist)" }
                text += " (\(song.at.formatted(date: .omitted, time: .shortened))"
                if isSaved(song, in: block) { text += ", already saved for \(areaName)" }
                return text + ")"
            }
            let head = running
                ? "Songs played so far in the running focus block \(Self.describe(block)), playing \(block.music.isEmpty ? "its music" : block.music):"
                : "Songs that played in the focus block \(Self.describe(block)), with its music \(block.music.isEmpty ? "from Spotify" : block.music):"
            return head + " " + lines.joined(separator: "; ") + ". "
                + "List them briefly with their numbers (just names and artists for a spoken answer if there are many, say the first few and how many more). "
                + "Offer to save any to the songs that kept the user going in \(areaName) (\u{201C}save the second one\u{201D}: focus_music save_played with number; number 0 saves them all)."
        }

        // save_played
        let saved = FocusMusicSaved.shared
        guard saved.isOn else {
            return "Saving songs is switched off (Focus screen, \u{201C}Songs that kept you going\u{201D}, the switch at its top right). Say so in one short sentence."
        }
        guard !block.songs.isEmpty else {
            return "No songs were noticed in that block, so there's nothing to save. Say so briefly."
        }
        guard let number else {
            return "Which song? Call focus_music played first, then save_played with the song's number (0 for all of them)."
        }
        guard number >= 0, number <= block.songs.count else {
            return "That block only had \(block.songs.count) song\(block.songs.count == 1 ? "" : "s"). Ask which one they meant."
        }
        let area = Self.area(from: areaText) ?? block.area
        let picked = number == 0 ? block.songs : [block.songs[number - 1]]
        var added: [String] = []
        var already: [String] = []
        for song in picked {
            let title = "\u{201C}\(song.name)\u{201D}" + (song.artist.isEmpty ? "" : " by \(song.artist)")
            if saved.savePlayed(trackID: song.trackID, name: song.name, artist: song.artist, area: area, blockName: block.name) {
                added.append(title)
            } else {
                already.append(title)
            }
        }
        let where_ = FocusMusicSaved.areaName(area)
        var text = ""
        if !added.isEmpty {
            text += "Saved \(added.joined(separator: ", ")) to the songs that kept the user going in \(where_) (\(saved.list(for: area).count) there now; Focus screen, \u{201C}Songs that kept you going\u{201D}). "
        }
        if !already.isEmpty {
            text += "\(already.joined(separator: ", ")) \(already.count == 1 ? "was" : "were") already saved for \(where_). "
        }
        return text + "Confirm in one short sentence."
    }

    /// One line for Joey's picture of the day: the last block with its own music, for a few hours
    /// after it ends, so "that block" and "the second one" make sense.
    func contextLine() -> String? {
        guard isOn, let block = blocks.first, !block.songs.isEmpty else { return nil }
        let count = "\(block.songs.count) song\(block.songs.count == 1 ? "" : "s")"
        if recording {
            return "The running focus block's music has played \(count) so far. For \u{201C}what's played this block?\u{201D}, use focus_music played."
        }
        guard let end = block.end, Date().timeIntervalSince(end) < 3 * 3600 else { return nil }
        return "The last focus block with its own music was \(Self.describe(block)) and played \(count). For \u{201C}what played in that block?\u{201D} use focus_music played; for \u{201C}save the second one\u{201D} use save_played with number."
    }

    /// "mind", "Mind blocks" → .mind. Empty or unknown → nil.
    private static func area(from text: String) -> LifeArea? {
        let word = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return nil }
        return LifeArea.allCases.first { word == $0.rawValue || word.hasPrefix($0.rawValue) || word.contains($0.title.lowercased()) }
    }
}

// MARK: - The switch

/// The switch, inside the Focus screen's "Music while focusing" panel.
struct FocusMusicPlayedSettings: View {
    @ObservedObject private var played = FocusMusicPlayed.shared

    var body: some View {
        Toggle("Remember what played in each block", isOn: $played.isOn)
            .help("Writes down the songs a block's music plays, so you can ask Joey \u{201C}what played in that block?\u{201D} and save any of them. Kept on this Mac only.")
    }
}

// MARK: - Focus screen

/// "Played in your last block", at the top of "Songs that kept you going" on the Focus screen:
/// the songs the last block's music played, each with play and a heart that saves it for the
/// block's area. A menu shows earlier blocks.
struct FocusMusicPlayedSection: View {
    @ObservedObject private var played = FocusMusicPlayed.shared
    @ObservedObject private var saved = FocusMusicSaved.shared
    @State private var chosen: UUID?
    @State private var showAll = false
    @State private var playing: UUID?

    private var block: FocusMusicPlayed.Block? {
        if let chosen, let found = played.blocks.first(where: { $0.id == chosen }) { return found }
        return played.blocks.first { !$0.songs.isEmpty }
    }

    var body: some View {
        if played.isOn, let block, !block.songs.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                header(block)
                Text(FocusMusicPlayed.describe(block) + (block.music.isEmpty ? "" : " · \(block.music)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                ForEach(Array((showAll ? block.songs : Array(block.songs.prefix(5))).enumerated()), id: \.element.id) { offset, song in
                    row(song, number: offset + 1, in: block)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
        }
    }

    private func header(_ block: FocusMusicPlayed.Block) -> some View {
        let isLatest = block.id == played.blocks.first?.id
        let running = isLatest && played.recording
        return HStack(spacing: 6) {
            Image(systemName: running ? "waveform" : "clock.arrow.circlepath")
                .font(.caption)
                .foregroundStyle(block.area?.color ?? Color.secondary)
                .frame(width: 16)
            Text(running ? "Playing in this block" : (isLatest ? "Played in your last block" : "Played in an earlier block"))
                .font(.subheadline.weight(.semibold))
            Text("\(block.songs.count)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            if played.blocks.filter({ !$0.songs.isEmpty }).count > 1 {
                Menu {
                    // The menu keeps to the last 30, as before the list grew to 100 for the monthly tile.
                    ForEach(Array(played.blocks.filter { !$0.songs.isEmpty }.prefix(30))) { other in
                        Button(FocusMusicPlayed.describe(other) + " · \(other.songs.count)") {
                            chosen = other.id
                            showAll = false
                        }
                    }
                } label: {
                    Text("Earlier blocks")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .font(.caption)
                .help("See what played in another block")
            }
            if block.songs.count > 5 {
                Button(showAll ? "Show fewer" : "Show all \(block.songs.count)") { showAll.toggle() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }
    }

    private func row(_ song: FocusMusicPlayed.Song, number: Int, in block: FocusMusicPlayed.Block) -> some View {
        let isSaved = saved.isSaved(song.trackID, area: block.area)
        return HStack(spacing: 10) {
            Text("\(number)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text((song.artist.isEmpty ? "" : song.artist + " · ") + song.at.formatted(date: .omitted, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            Button {
                playing = song.id
                Task {
                    if !(await SpotifyService.shared.play(uri: song.trackID)) {
                        NSSound.beep()
                    }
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
            if saved.isOn {
                Button {
                    played.toggleSaved(song, in: block)
                } label: {
                    Image(systemName: isSaved ? "heart.fill" : "heart")
                        .foregroundStyle(isSaved ? Color.pink : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(isSaved ? "Saved for \(FocusMusicSaved.areaName(block.area)). Click to take it off."
                      : "Save it: it kept you going in \(FocusMusicSaved.areaName(block.area))")
                .accessibilityLabel(isSaved ? "Saved song, remove" : "Save this song")
            }
        }
        .frame(minHeight: 26)
    }
}

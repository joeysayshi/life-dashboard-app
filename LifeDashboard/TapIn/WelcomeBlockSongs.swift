import SwiftUI
import AppKit

// MARK: - "Songs from that block" on the welcome screen

/// Songs from that block (28 Nov): after tapping in, the welcome screen offers the songs that
/// played twice or more in your last focus block (from "What played in that block",
/// Services/FocusMusicPlayed.swift), each with play and a heart, so the ones you kept coming back
/// to can be saved to "Songs that kept you going" (Services/FocusMusicSaved.swift) in one click.
/// They're saved for the block's area, the same as the hearts on the Focus screen.
/// It sits on its own small card under Today's habits, and only for a block that ended in the last
/// 12 hours. It hides while a block is running, once every repeated song is already saved, and for
/// that block after ×. Up to three songs, most played first.
/// Only shows while "Remember what played in each block" and the song hearts are on, so it never
/// switches anything on by itself.
/// Switch: Tap In screen, "Customise the welcome screen", Today's habits:
/// "Offer songs that played twice in your last block" (UserDefaults welcome.blockSongs, on).
/// welcome.blockSongsClosed keeps the id of the block closed with ×. Nothing new goes online.
@MainActor
enum WelcomeBlockSongs {
    static let key = "welcome.blockSongs"
    static let closedKey = "welcome.blockSongsClosed"
    /// A song counts when it played at least this many times in the block.
    static let fewestPlays = 2
    /// How long after the block ends it's still offered.
    static let freshFor: TimeInterval = 12 * 3600
    /// No more than this many songs on the card.
    static let limit = 3

    /// A song that played more than once, with how many times.
    struct Repeated: Identifiable {
        var song: FocusMusicPlayed.Song
        var plays: Int
        var id: String { song.trackID }
    }

    /// The last finished block, while it's fresh and not closed with ×.
    static func block() -> FocusMusicPlayed.Block? {
        let played = FocusMusicPlayed.shared
        let d = UserDefaults.standard
        let isOn = d.object(forKey: key) as? Bool ?? true
        guard isOn, played.isOn, FocusMusicSaved.shared.isOn, !played.recording,
              !FocusTimer.shared.isActive else { return nil }
        guard let block = played.blocks.first(where: { $0.end != nil && !$0.songs.isEmpty }),
              let end = block.end, Date().timeIntervalSince(end) < freshFor,
              d.string(forKey: closedKey) != block.id.uuidString
        else { return nil }
        return block
    }

    /// The block's songs that played twice or more: most plays first, then the first heard.
    static func repeated(in block: FocusMusicPlayed.Block) -> [Repeated] {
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
        let list = order.compactMap { id -> Repeated? in
            guard let plays = counts[id], plays >= fewestPlays, let song = first[id] else { return nil }
            return Repeated(song: song, plays: plays)
        }
        let indexed = Array(list.enumerated())
        let sorted = indexed.sorted { a, b in
            if a.element.plays != b.element.plays { return a.element.plays > b.element.plays }
            return a.offset < b.offset
        }
        return Array(sorted.map { $0.element }.prefix(limit))
    }

    /// True while the card has something to show.
    static func shows() -> Bool {
        guard let block = block() else { return false }
        let songs = repeated(in: block)
        guard !songs.isEmpty else { return false }
        // Keeps showing after a save made here, so the filled heart (and taking it back) stays.
        if WelcomeBlockSongsMemory.shared.touched == block.id { return true }
        return songs.contains { !FocusMusicSaved.shared.isSaved($0.song.trackID, area: block.area) }
    }
}

/// Remembers that a heart on the card was clicked for a block, so the card doesn't vanish the
/// moment its last song is saved.
@MainActor
final class WelcomeBlockSongsMemory: ObservableObject {
    static let shared = WelcomeBlockSongsMemory()
    @Published var touched: UUID?
    private init() {}
}

/// The card itself, under Today's habits. Shows nothing when there's nothing to offer.
@MainActor
struct WelcomeBlockSongsRow: View {
    @ObservedObject private var played = FocusMusicPlayed.shared
    @ObservedObject private var saved = FocusMusicSaved.shared
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var memory = WelcomeBlockSongsMemory.shared
    @AppStorage(WelcomeBlockSongs.key) private var isOn = true
    @AppStorage(WelcomeBlockSongs.closedKey) private var closed = ""
    @State private var playing: String?
    /// Closes the welcome screen (used by "All songs").
    let close: () -> Void

    var body: some View {
        // Reads the observed values so the card follows them.
        let _ = (played.blocks.count, played.recording, played.isOn, saved.songs.count, saved.isOn,
                 timer.isActive, memory.touched, isOn, closed)
        if WelcomeBlockSongs.shows(), let block = WelcomeBlockSongs.block() {
            card(block, songs: WelcomeBlockSongs.repeated(in: block))
                .transition(.opacity)
        }
    }

    private func card(_ block: FocusMusicPlayed.Block, songs: [WelcomeBlockSongs.Repeated]) -> some View {
        let color = block.area?.color ?? Theme.accent
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(color))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Songs you went back to in your last block")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(FocusMusicPlayed.describe(block) + " · save for \(FocusMusicSaved.areaName(block.area))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 8)
                Button("All songs") {
                    Router.shared.pane = .focus
                    close()
                    TapIn.openMainWindow()
                }
                .buttonStyle(.borderless)
                .font(.callout)
                .foregroundStyle(.secondary)
                .help("Everything that played in that block, on the Focus screen under \u{201C}Songs that kept you going\u{201D}")
                Button {
                    closed = block.id.uuidString
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Not for this block")
                .accessibilityLabel("Hide songs from this block")
            }
            ForEach(songs) { item in
                row(item, in: block)
            }
            .padding(.leading, 36)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private func row(_ item: WelcomeBlockSongs.Repeated, in block: FocusMusicPlayed.Block) -> some View {
        let song = item.song
        let isSaved = saved.isSaved(song.trackID, area: block.area)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(song.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text((song.artist.isEmpty ? "" : song.artist + " · ") + "played \(item.plays) times")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            Button {
                playing = song.trackID
                Task {
                    if !(await SpotifyService.shared.play(uri: song.trackID)) { NSSound.beep() }
                    playing = nil
                }
            } label: {
                if playing == song.trackID {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "play.fill")
                }
            }
            .buttonStyle(.borderless)
            .disabled(playing != nil)
            .help("Play \u{201C}\(song.name)\u{201D} in Spotify")
            Button {
                memory.touched = block.id
                withAnimation(.easeOut(duration: 0.15)) {
                    played.toggleSaved(song, in: block)
                }
            } label: {
                Image(systemName: isSaved ? "heart.fill" : "heart")
                    .foregroundStyle(isSaved ? Color.pink : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(isSaved ? "Saved for \(FocusMusicSaved.areaName(block.area)). Click to take it off."
                  : "Save it: it kept you going in \(FocusMusicSaved.areaName(block.area))")
            .accessibilityLabel(isSaved ? "Saved song, remove" : "Save this song")
        }
        .frame(minHeight: 26)
        .contextMenu {
            Button(isSaved ? "Take it off \(FocusMusicSaved.areaName(block.area))" : "Save for \(FocusMusicSaved.areaName(block.area))") {
                memory.touched = block.id
                played.toggleSaved(song, in: block)
            }
            Button("Play in Spotify") {
                Task { await SpotifyService.shared.play(uri: song.trackID) }
            }
        }
    }
}

/// The switch, inside "Customise the welcome screen", Today's habits.
struct WelcomeBlockSongsSettings: View {
    @AppStorage(WelcomeBlockSongs.key) private var isOn = true

    var body: some View {
        Toggle(isOn: $isOn) {
            Label("Offer songs that played twice in your last block", systemImage: "music.note.list")
        }
        .help("After a focus block with its own music, the welcome screen shows the songs that played twice or more in it (for 12 hours), each with a heart to save it to \u{201C}Songs that kept you going\u{201D}. Needs \u{201C}Remember what played in each block\u{201D} on (Focus screen).")
    }
}

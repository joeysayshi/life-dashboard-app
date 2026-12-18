import SwiftUI
import AppKit

// MARK: - "Songs from that block" in the menu bar panel

/// Songs from that block in the menu bar panel (28 Nov): the same offer as the welcome screen's card
/// (TapIn/WelcomeBlockSongs.swift), under the timer in the menu bar panel while it's idle after a
/// focus block, so the songs you kept coming back to can be saved without tapping in.
/// It lists the songs that played twice or more in your last focus block (from "What played in
/// that block", Services/FocusMusicPlayed.swift), up to three, most played first, each with play and
/// a heart. The heart saves the song to "Songs that kept you going" for the block's area.
/// Only for a block that ended in the last 12 hours, never while a block runs, and it hides once
/// every repeated song is already saved.
/// It shares its answers with the welcome screen's card: × closes both for that block
/// (welcome.blockSongsClosed), and a heart clicked in either place keeps both showing so it can be
/// taken back.
/// Only shows while "Remember what played in each block" and the song hearts are on, so it never
/// switches anything on by itself.
/// Switch: Settings, General, "Focus timer": "Offer songs from your last block in the menu bar panel"
/// (UserDefaults menuBar.blockSongs, on). Nothing new is stored or goes online.
@MainActor
enum MenuBarBlockSongs {
    static let key = "menuBar.blockSongs"

    /// The last finished block, while it's fresh and not closed with × (here or on the welcome screen).
    /// Same rules as WelcomeBlockSongs.block(), but with the menu bar's own switch.
    static func block() -> FocusMusicPlayed.Block? {
        let played = FocusMusicPlayed.shared
        let d = UserDefaults.standard
        let isOn = d.object(forKey: key) as? Bool ?? true
        guard isOn, played.isOn, FocusMusicSaved.shared.isOn, !played.recording,
              !FocusTimer.shared.isActive else { return nil }
        guard let block = played.blocks.first(where: { $0.end != nil && !$0.songs.isEmpty }),
              let end = block.end, Date().timeIntervalSince(end) < WelcomeBlockSongs.freshFor,
              d.string(forKey: WelcomeBlockSongs.closedKey) != block.id.uuidString
        else { return nil }
        return block
    }

    /// True while the row has something to show.
    static func shows() -> Bool {
        guard let block = block() else { return false }
        let songs = WelcomeBlockSongs.repeated(in: block)
        guard !songs.isEmpty else { return false }
        // Keeps showing after a save, so the filled heart (and taking it back) stays.
        if WelcomeBlockSongsMemory.shared.touched == block.id { return true }
        return songs.contains { !FocusMusicSaved.shared.isSaved($0.song.trackID, area: block.area) }
    }
}

/// The row itself, under the timer while it's idle. Shows nothing when there's nothing to offer.
@MainActor
struct MenuBarBlockSongsRow: View {
    @ObservedObject private var played = FocusMusicPlayed.shared
    @ObservedObject private var saved = FocusMusicSaved.shared
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var memory = WelcomeBlockSongsMemory.shared
    @AppStorage(MenuBarBlockSongs.key) private var isOn = true
    /// Shared with the welcome screen's card: × in either place closes both for that block.
    @AppStorage(WelcomeBlockSongs.closedKey) private var closed = ""
    @State private var playing: String?
    /// Opens the Focus screen in the main window ("All songs").
    let open: () -> Void

    var body: some View {
        // Reads the observed values so the row follows them.
        let _ = (played.blocks.count, played.recording, played.isOn, saved.songs.count, saved.isOn,
                 timer.isActive, memory.touched, isOn, closed)
        Group {
            if MenuBarBlockSongs.shows(), let block = MenuBarBlockSongs.block() {
                content(block, songs: WelcomeBlockSongs.repeated(in: block))
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: closed)
    }

    private func content(_ block: FocusMusicPlayed.Block, songs: [WelcomeBlockSongs.Repeated]) -> some View {
        let color = block.area?.color ?? Theme.accent
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(color))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Songs you went back to")
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(FocusMusicPlayed.describe(block) + " · save for \(FocusMusicSaved.areaName(block.area))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 4)
                Button {
                    open()
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.caption.weight(.semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("All songs from that block, on the Focus screen under \u{201C}Songs that kept you going\u{201D}")
                .accessibilityLabel("Open all songs from that block")
                Button {
                    closed = block.id.uuidString
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Not for this block (hides it on the welcome screen too)")
                .accessibilityLabel("Hide songs from this block")
            }
            ForEach(songs) { item in
                row(item, in: block)
            }
            .padding(.leading, 32)
        }
        .accessibilityElement(children: .contain)
    }

    private func row(_ item: WelcomeBlockSongs.Repeated, in block: FocusMusicPlayed.Block) -> some View {
        let song = item.song
        let isSaved = saved.isSaved(song.trackID, area: block.area)
        let area = FocusMusicSaved.areaName(block.area)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(song.name)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text((song.artist.isEmpty ? "" : song.artist + " · ") + "played \(item.plays) times")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            Button {
                playing = song.trackID
                Task {
                    if !(await SpotifyService.shared.play(uri: song.trackID)) { NSSound.beep() }
                    playing = nil
                }
            } label: {
                if playing == song.trackID {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "play.fill")
                }
            }
            .buttonStyle(.borderless)
            .disabled(playing != nil)
            .help("Play \u{201C}\(song.name)\u{201D} in Spotify")
            .accessibilityLabel("Play \(song.name)")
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
            .help(isSaved ? "Saved for \(area). Click to take it off."
                  : "Save it: it kept you going in \(area)")
            .accessibilityLabel(isSaved ? "Saved song, remove" : "Save this song")
        }
        .frame(minHeight: 24)
        .contextMenu {
            Button(isSaved ? "Take it off \(area)" : "Save for \(area)") {
                memory.touched = block.id
                played.toggleSaved(song, in: block)
            }
            Button("Play in Spotify") {
                Task { await SpotifyService.shared.play(uri: song.trackID) }
            }
        }
    }
}

/// The switch, in Settings, General, "Focus timer".
struct MenuBarBlockSongsSettings: View {
    @AppStorage(MenuBarBlockSongs.key) private var isOn = true

    var body: some View {
        Toggle("Offer songs from your last block in the menu bar panel", isOn: $isOn)
            .help("After a focus block with its own music, the menu bar panel shows the songs that played twice or more in it under the idle timer (for 12 hours), each with a heart to save it to \u{201C}Songs that kept you going\u{201D}. Needs \u{201C}Remember what played in each block\u{201D} on (Focus screen).")
    }
}

import SwiftUI

// MARK: - Focus music in the menu bar panel

/// While a focus block runs with its own music (Music while focusing, Services/FocusMusic.swift),
/// the menu bar panel's music row becomes a small "Playing for this block" line: what's playing,
/// the area it's for, and pause and skip buttons. Pausing here only pauses the music; the block
/// carries on, and resuming the block after a pause won't start the music again behind your back.
/// When no block music is playing, the panel's usual Spotify row shows as before.
///
/// Switch: Settings, General, "Focus timer": "Show the block's music in the menu bar panel"
/// (UserDefaults menuBar.focusMusic, on). It only uses the Spotify app on this Mac, nothing new goes online.
@MainActor
enum MenuBarFocusMusic {
    static let key = "menuBar.focusMusic"
}

/// The line itself, or `fallback` (the panel's usual music row) when there's no block music.
@MainActor
struct MenuBarFocusMusicRow<Fallback: View>: View {
    @ObservedObject private var music = FocusMusic.shared
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var spotify = SpotifyService.shared
    @AppStorage(MenuBarFocusMusic.key) private var isOn = true
    @State private var isBusy = false
    private let fallback: Fallback

    init(@ViewBuilder fallback: () -> Fallback) {
        self.fallback = fallback()
    }

    private var showing: Bool {
        isOn && music.isOn && music.startedByUs && timer.isActive && timer.phase == .focus
    }

    /// Paused by hand, with the block, or Spotify itself says it's paused.
    private var isPaused: Bool {
        if music.heldByHand || music.pausedByUs { return true }
        if let now = spotify.now { return !now.isPlaying }
        return false
    }

    var body: some View {
        if showing {
            row
        } else {
            fallback
        }
    }

    private var row: some View {
        HStack(spacing: 10) {
            Image(systemName: isPaused ? "headphones" : "waveform")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x1DB954).opacity(isPaused ? 0.55 : 1)))
            VStack(alignment: .leading, spacing: 1) {
                Text(trackLine)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 4) {
                    if let area = music.playingArea {
                        Circle().fill(area.color).frame(width: 6, height: 6)
                    }
                    Text(statusLine)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                button(isPaused ? "play.fill" : "pause.fill",
                       help: isPaused ? "Carry on with the block's music" : "Pause the music (the block keeps running)") {
                    if isPaused { await music.carryOnByHand() } else { await music.holdByHand() }
                }
                button("forward.fill", help: "Skip to the next song") {
                    await music.skipByHand()
                }
                // Save the song for the block's area (Services/FocusMusicSaved.swift).
                FocusMusicSaveHeart(compact: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Music for this focus block")
    }

    /// The song playing now when Spotify's connected on the Music screen, otherwise what started.
    private var trackLine: String {
        if let now = spotify.now, !now.name.isEmpty {
            return now.artist.isEmpty ? now.name : "\(now.name) · \(now.artist)"
        }
        return music.playingName.isEmpty ? "What Spotify last played" : music.playingName
    }

    private var statusLine: String {
        let state: String
        if music.heldByHand { state = "Paused · the block carries on" }
        else if music.pausedByUs { state = "Paused with the block" }
        else { state = "Playing for this block" }
        var parts = [state]
        if let area = music.playingArea { parts.append(area.title) }
        // The playlist's name, when the top line is showing the song instead.
        if spotify.now != nil, !music.playingName.isEmpty { parts.append(music.playingName) }
        return parts.joined(separator: " · ")
    }

    private func button(_ symbol: String, help: String, _ action: @escaping () async -> Void) -> some View {
        Button {
            guard !isBusy else { return }
            isBusy = true
            Task {
                await action()
                await spotify.refresh()
                isBusy = false
            }
        } label: {
            Image(systemName: symbol)
                .frame(width: 22, height: 18)
        }
        .buttonStyle(.borderless)
        .disabled(isBusy)
        .help(help)
    }
}

/// The switch, in Settings, General, "Focus timer".
struct MenuBarFocusMusicSettings: View {
    @AppStorage(MenuBarFocusMusic.key) private var isOn = true

    var body: some View {
        Toggle("Show the block's music in the menu bar panel", isOn: $isOn)
            .help("While a focus block plays its own music (Music while focusing, on the Focus screen), the menu bar panel shows what's playing for the block, with pause and skip. Pausing there pauses only the music.")
    }
}

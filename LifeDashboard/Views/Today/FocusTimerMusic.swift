import SwiftUI

// MARK: - Focus music on the Focus screen's timer

/// While a focus block runs with its own music (Music while focusing, Services/FocusMusic.swift),
/// the Focus screen's timer gets a small "Playing for this block" card right under the ring:
/// the song, the area it's for, and pause and skip buttons. It's the same line as the menu bar
/// panel's (Views/Today/MenuBarFocusMusic.swift) and the welcome screen's
/// (TapIn/WelcomeFocusMusic.swift) and uses the same FocusMusic calls, so pausing here only
/// pauses the music; the block carries on, and resuming the block after a pause won't start the
/// music again behind your back.
///
/// Switch: Focus screen, "Music while focusing" panel: "Show the block's music under the timer"
/// (UserDefaults focusMusic.onTimer, on). It only uses the Spotify app on this Mac, nothing new
/// goes online or is saved.
@MainActor
enum FocusTimerMusic {
    static let key = "focusMusic.onTimer"
}

/// The card itself. Shows nothing when there's no block music.
@MainActor
struct FocusTimerMusicRow: View {
    @ObservedObject private var music = FocusMusic.shared
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var spotify = SpotifyService.shared
    @AppStorage(FocusTimerMusic.key) private var isOn = true
    @State private var isBusy = false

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
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
                .frame(maxWidth: 380)
                .transition(.opacity)
        }
    }

    private var row: some View {
        HStack(spacing: 10) {
            Image(systemName: isPaused ? "headphones" : "waveform")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color(hex: 0x1DB954).opacity(isPaused ? 0.55 : 1)))
            VStack(alignment: .leading, spacing: 2) {
                Text(trackLine)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 5) {
                    if let area = music.playingArea {
                        Circle().fill(area.color).frame(width: 7, height: 7)
                    }
                    Text(statusLine)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                button(isPaused ? "play.fill" : "pause.fill",
                       help: isPaused ? "Carry on with the block's music" : "Pause the music (the block keeps running)") {
                    if isPaused { await music.carryOnByHand() } else { await music.holdByHand() }
                }
                button("forward.fill", help: "Skip to the next song") {
                    await music.skipByHand()
                }
                // Save the song for the block's area (Services/FocusMusicSaved.swift).
                FocusMusicSaveHeart()
            }
        }
        .animation(.easeOut(duration: 0.2), value: isPaused)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Music for this focus block")
        // Keeps the song name fresh while the Focus screen is up.
        .task {
            while !Task.isCancelled {
                await spotify.refresh()
                try? await Task.sleep(for: .seconds(15))
            }
        }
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
                .font(.callout)
                .frame(width: 26, height: 20)
        }
        .buttonStyle(.bordered)
        .disabled(isBusy)
        .help(help)
    }
}

/// The switch, inside the Focus screen's "Music while focusing" panel.
struct FocusTimerMusicSettings: View {
    @AppStorage(FocusTimerMusic.key) private var isOn = true

    var body: some View {
        Toggle("Show the block's music under the timer", isOn: $isOn)
            .help("While a focus block plays its own music, the timer shows what's playing for the block, with pause and skip. Pausing there pauses only the music.")
    }
}

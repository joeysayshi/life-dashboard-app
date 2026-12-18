import SwiftUI

// MARK: - Focus music on the welcome screen

/// While a focus block runs with its own music (Music while focusing, Services/FocusMusic.swift),
/// the welcome screen's focus row (under "Today's habits") gets a small "Playing for this block"
/// line: the song, the area it's for, and pause and skip buttons. It's the same line as the menu
/// bar panel's (Views/Today/MenuBarFocusMusic.swift) and uses the same FocusMusic calls, so
/// pausing here only pauses the music; the block carries on, and resuming the block after a
/// pause won't start the music again behind your back.
/// When the focus row itself isn't showing (the daily focus goal is off), the line shows on its
/// own card under the habits instead, so it's never missing while a block plays music.
///
/// Switch: Tap In screen, "Customise the welcome screen", Today's habits:
/// "Show the block's music with pause and skip" (UserDefaults welcome.focusMusic, on).
/// It only uses the Spotify app on this Mac, nothing new goes online or is saved.
@MainActor
enum WelcomeFocusMusic {
    static let key = "welcome.focusMusic"

    /// True while a block is playing its own music and the switch is on.
    static func shows() -> Bool {
        let isOn = UserDefaults.standard.object(forKey: key) as? Bool ?? true
        let music = FocusMusic.shared
        let timer = FocusTimer.shared
        return isOn && music.isOn && music.startedByUs && timer.isActive && timer.phase == .focus
    }
}

/// The line itself. `onOwnCard` gives it the welcome screen's soft card, for when the focus row
/// isn't there to hold it.
@MainActor
struct WelcomeFocusMusicRow: View {
    @ObservedObject private var music = FocusMusic.shared
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var spotify = SpotifyService.shared
    @AppStorage(WelcomeFocusMusic.key) private var isOn = true
    var onOwnCard = false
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
            if onOwnCard {
                row
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // Lined up under the streak's text (ring 34 + gap 14), like the "Again" chips.
                row.padding(.leading, 48)
            }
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
        // Keeps the song name fresh while the welcome screen is up.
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

/// The switch, inside "Customise the welcome screen", Today's habits.
struct WelcomeFocusMusicSettings: View {
    @AppStorage(WelcomeFocusMusic.key) private var isOn = true

    var body: some View {
        Toggle(isOn: $isOn) {
            Label("Show the block's music with pause and skip", systemImage: "music.note")
        }
        .help("While a focus block plays its own music (Music while focusing, on the Focus screen), the focus row shows what's playing for the block, with pause and skip. Pausing there pauses only the music.")
    }
}

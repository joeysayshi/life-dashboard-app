import SwiftUI

// MARK: - Now playing on the welcome screen

/// The "Now playing" block on the welcome screen: what Spotify is playing (artwork, song, artist,
/// how far through) with previous, play/pause and next, so you can carry on where you left off
/// without opening anything. When nothing is playing it offers to resume, and the last few songs
/// you played (from the Music screen's history in AppStore.shared) as one-click "Play again" chips.
/// Uses the Spotify app through AppleScript like the Music screen (SpotifyService), so nothing
/// new goes online. Shows only once Spotify has been connected on the Music screen, so it never
/// asks for a permission by itself. Switched on and off (and moved) on the Tap In screen,
/// "Customise the welcome screen".
struct WelcomeMusicRow: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var spotify = SpotifyService.shared
    /// Closes the welcome screen (used by "Open Music").
    let close: () -> Void

    /// True while Spotify is being opened in the background for a chip or Resume.
    @State private var starting = false

    var body: some View {
        if spotify.isConnected, spotify.status != .denied {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text("Now playing")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    if let now = spotify.now, now.isPlaying {
                        // A small green dot, the same green as Spotify, while music is on.
                        Circle()
                            .fill(Color(hex: 0x1DB954))
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 0)
                    Button {
                        Router.shared.pane = .music
                        close()
                        TapIn.openMainWindow()
                    } label: {
                        Label("Open Music", systemImage: Pane.music.symbol)
                            .font(.callout)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Your history, playlists and every control")
                }

                if let now = spotify.now {
                    player(now)
                } else {
                    quiet
                }

                // The last few songs, so one click brings one back. Only while nothing is playing.
                if !(spotify.now?.isPlaying ?? false), !recent.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], alignment: .leading, spacing: 12) {
                        ForEach(recent) { play in
                            WelcomeTrackChip(play: play, busy: starting) {
                                Task { await start(uri: play.trackID) }
                            }
                        }
                    }
                }

                if let problem = spotify.problem {
                    Text(problem)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onAppear { spotify.attach() }
            .onDisappear { spotify.detach() }
            .animation(.easeOut(duration: 0.2), value: spotify.now?.trackID)
        }
    }

    // MARK: Pieces

    /// The song playing (or paused) now, with its controls.
    private func player(_ now: NowPlaying) -> some View {
        HStack(spacing: 16) {
            Artwork(url: now.artworkURL)
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(now.name)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    Text(now.album.isEmpty ? now.artist : "\(now.artist) · \(now.album)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                progress(now)
            }
            Spacer(minLength: 12)
            HStack(spacing: 18) {
                control("backward.fill", help: "Previous track") { await spotify.previous() }
                control(now.isPlaying ? "pause.circle.fill" : "play.circle.fill",
                        help: now.isPlaying ? "Pause" : "Play", size: 34) { await spotify.toggle() }
                control("forward.fill", help: "Next track") { await spotify.next() }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    /// A thin bar showing how far through the song you are, with the times either side.
    private func progress(_ now: NowPlaying) -> some View {
        let fraction = now.duration > 0 ? min(1, max(0, now.position / now.duration)) : 0
        return HStack(spacing: 8) {
            Text(clock(now.position))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    Capsule().fill(Theme.accent)
                        .frame(width: proxy.size.width * fraction)
                }
            }
            .frame(height: 4)
            .frame(maxWidth: 360)
            .accessibilityHidden(true)
            Text(clock(now.duration))
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }

    /// Spotify is closed or stopped: say so, with Resume.
    private var quiet: some View {
        HStack(spacing: 12) {
            Image(systemName: "music.note")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)
            Text(spotify.status == .notRunning ? "Spotify is closed." : "Nothing playing.")
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button {
                Task { await start(uri: nil) }
            } label: {
                Label(starting ? "Starting…" : "Resume", systemImage: "play.fill")
            }
            .disabled(starting)
            .help("Carry on with what Spotify last played")
        }
    }

    private func control(_ symbol: String, help: String, size: CGFloat = 18,
                         action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size))
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: Data and actions

    /// The last three different songs played (newest first), from the Music screen's history.
    private var recent: [TrackPlay] {
        var seen = Set<String>()
        var list: [TrackPlay] = []
        for play in store.data.plays.reversed() where play.trackID.hasPrefix("spotify:") {
            if play.trackID == spotify.now?.trackID { continue }
            if seen.insert(play.trackID).inserted { list.append(play) }
            if list.count == 3 { break }
        }
        return list
    }

    /// Plays a song (or resumes when uri is nil), opening Spotify in the background first if
    /// it's closed, so the welcome screen stays in front.
    private func start(uri: String?) async {
        guard !starting else { return }
        starting = true
        defer { starting = false }
        if !MacActions.isRunning("Spotify") {
            guard await openSpotifyQuietly() else { return }
        }
        if !(await play(uri)) {
            // Spotify that has only just opened sometimes needs another moment.
            try? await Task.sleep(for: .seconds(2))
            _ = await play(uri)
        }
        await spotify.refresh()
    }

    private func play(_ uri: String?) async -> Bool {
        if let uri { return await spotify.play(uri: uri) }
        return await spotify.play()
    }

    /// Opens Spotify without bringing it to the front, and waits until it can take commands.
    private func openSpotifyQuietly() async -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: app, configuration: config, completionHandler: nil)
        for _ in 0..<30 {
            if MacActions.isRunning("Spotify") { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        guard MacActions.isRunning("Spotify") else { return false }
        try? await Task.sleep(for: .seconds(3))
        return true
    }

    private func clock(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// One recently played song as a "Play again" chip. The whole chip is the button.
private struct WelcomeTrackChip: View {
    let play: TrackPlay
    let busy: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Artwork(url: play.artworkURL)
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text(play.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(play.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "play.fill")
                    .font(.caption)
                    .foregroundStyle(hovering ? Theme.accent : Color.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.1 : 0.04))
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
        }
        .help("Play again: played \(play.date.formatted(.relative(presentation: .named)))")
        .accessibilityLabel("Play \(play.name) by \(play.artist) again")
    }
}

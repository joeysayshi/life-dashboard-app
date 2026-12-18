import SwiftUI

struct MusicView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var spotify: SpotifyService

    @State private var search = ""
    @State private var scrub: Double? = nil
    @State private var volume: Double = 50

    private var subtitle: String {
        switch spotify.status {
        case .notConnected: return "Spotify, from your desk."
        case .notRunning: return "Spotify isn't open."
        case .denied: return "macOS is blocking access to Spotify."
        case .stopped: return "Nothing queued."
        case .active: return spotify.now?.isPlaying == true ? "Playing now." : "Paused."
        }
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    PageHeader("Music", subtitle: subtitle) {
                        if spotify.isConnected {
                            TextField("Search Spotify", text: $search)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 240)
                                .onSubmit {
                                    // Signed in: search right here, in the library below.
                                    if !SpotifyWeb.shared.isSignedIn { spotify.search(search) } else {
                                        let text = search
                                        Task { await SpotifyWeb.shared.search(text) }
                                    }
                                    search = ""
                                }
                        }
                    }

                    switch spotify.status {
                    case .notConnected:
                        Surface {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Connect Spotify")
                                    .font(.headline)
                                Text("Life Dashboard controls the Spotify app on this Mac directly, so there is no account sign-in. macOS will ask once whether to allow it.")
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button("Connect Spotify") { spotify.connect() }
                                    .buttonStyle(.borderedProminent)
                            }
                        }
                    case .denied:
                        Surface {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Spotify access is switched off")
                                    .font(.headline)
                                Text("Allow Life Dashboard to control Spotify in System Settings, under Privacy & Security, Automation.")
                                    .foregroundStyle(.secondary)
                                Button("Open System Settings") {
                                    MacControl.openPrivacySettings("Privacy_Automation")
                                }
                            }
                        }
                    case .notRunning:
                        Surface {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Spotify is closed")
                                    .font(.headline)
                                Button("Open Spotify") {
                                    Task {
                                        await MacActions.openApp("Spotify")
                                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                                        await spotify.refresh()
                                    }
                                }
                            }
                        }
                    case .stopped, .active:
                        EmptyView()
                    }

                    if geo.size.width >= 980 {
                        HStack(alignment: .top, spacing: Theme.gap) {
                            player
                                .frame(width: 420)
                            VStack(spacing: Theme.gap) {
                                listeningStats
                                history
                            }
                        }
                    } else {
                        VStack(spacing: Theme.gap) {
                            player
                            listeningStats
                            history
                        }
                    }

                    // Playlists, liked songs, search and devices, through Spotify's Web API.
                    SpotifyLibrarySection()
                }
                .padding(Theme.pagePadding)
                .frame(maxWidth: 1300, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .pageBackground()
        .onAppear { spotify.attach() }
        .onDisappear { spotify.detach() }
        .onChange(of: spotify.now?.volume) { _, newValue in
            if let newValue { volume = Double(newValue) }
        }
    }

    private func clock(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    @ViewBuilder
    private var player: some View {
        if let now = spotify.now {
            Surface(padding: 20) {
                VStack(alignment: .leading, spacing: 16) {
                    Artwork(url: now.artworkURL)
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1, contentMode: .fit)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(now.name)
                            .font(.title2.weight(.semibold))
                            .lineLimit(2)
                        Text(now.artist)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(now.album)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    VStack(spacing: 2) {
                        Slider(
                            value: Binding(
                                get: { scrub ?? now.position },
                                set: { scrub = $0 }
                            ),
                            in: 0...max(1, now.duration)
                        ) { editing in
                            if !editing, let target = scrub {
                                Task {
                                    await spotify.seek(to: target)
                                    scrub = nil
                                }
                            }
                        }
                        .controlSize(.small)
                        .accessibilityLabel("Position in track")
                        HStack {
                            Text(clock(scrub ?? now.position))
                            Spacer()
                            Text(clock(now.duration))
                        }
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 22) {
                        Button {
                            Task { await spotify.setShuffling(!now.shuffling) }
                        } label: {
                            Image(systemName: "shuffle")
                                .foregroundStyle(now.shuffling ? Theme.accent : Color.secondary)
                        }
                        .help(now.shuffling ? "Turn shuffle off" : "Shuffle")
                        Spacer()
                        Button {
                            Task { await spotify.previous() }
                        } label: {
                            Image(systemName: "backward.fill").font(.title2)
                        }
                        .help("Previous track")
                        Button {
                            Task { await spotify.toggle() }
                        } label: {
                            Image(systemName: now.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.system(size: 46))
                        }
                        .help(now.isPlaying ? "Pause" : "Play")
                        Button {
                            Task { await spotify.next() }
                        } label: {
                            Image(systemName: "forward.fill").font(.title2)
                        }
                        .help("Next track")
                        Spacer()
                        Button {
                            Task { await spotify.setRepeating(!now.repeating) }
                        } label: {
                            Image(systemName: "repeat")
                                .foregroundStyle(now.repeating ? Theme.accent : Color.secondary)
                        }
                        .help(now.repeating ? "Turn repeat off" : "Repeat")
                    }
                    .buttonStyle(.plain)

                    if let problem = spotify.problem {
                        Text(problem)
                            .font(.callout)
                            .foregroundStyle(Theme.warn)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "speaker.fill")
                            .foregroundStyle(.secondary)
                        Slider(value: $volume, in: 0...100) { editing in
                            if !editing {
                                Task { await spotify.setVolume(Int(volume)) }
                            }
                        }
                        .controlSize(.small)
                        .accessibilityLabel("Spotify volume")
                        Image(systemName: "speaker.wave.3.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onAppear { volume = Double(now.volume) }
        } else if spotify.status == .stopped {
            Surface {
                EmptyHint(symbol: "music.note", title: "Nothing queued",
                          message: "Start something in Spotify and it appears here.")
            }
        }
    }

    private var listeningStats: some View {
        let today = store.data.plays.filter { Day.isSameDay($0.date, Date()) }
        let weekStart = Day.adding(-6, to: Day.start(Date()))
        let week = store.data.plays.filter { $0.date >= weekStart }
        let minutes = week.reduce(0) { $0 + $1.seconds } / 60
        var counts: [String: Int] = [:]
        for play in week { counts[play.artist, default: 0] += 1 }
        let top = counts.max { $0.value < $1.value }?.key ?? "–"
        return HStack(spacing: Theme.gap) {
            StatTile(value: "\(today.count)", label: "Tracks today")
            StatTile(value: minutes >= 60 ? "\((Double(minutes) / 60).trimmed) h" : "\(minutes) min", label: "Last 7 days")
            StatTile(value: top, label: "Most played artist", detail: "This week")
        }
    }

    private var history: some View {
        let recent = Array(store.data.plays.suffix(40).reversed())
        return Panel("Recently played") {
            Text("Logged while this app is open")
                .font(.callout)
                .foregroundStyle(.secondary)
        } content: {
            if recent.isEmpty {
                Text("Tracks you listen to show up here, and you can jump back to any of them.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(recent) { play in
                        Button {
                            Task { await spotify.play(uri: play.trackID) }
                        } label: {
                            HStack(spacing: 10) {
                                Artwork(url: play.artworkURL)
                                    .frame(width: 34, height: 34)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(play.name)
                                        .lineLimit(1)
                                    Text(play.artist)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Text(Day.isSameDay(play.date, Date()) ? play.date.formatted(date: .omitted, time: .shortened) : Day.relativeLabel(play.date))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Play again")
                    }
                }
            }
        }
    }
}

struct Artwork: View {
    var url: String

    var body: some View {
        AsyncImage(url: URL(string: url)) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            default:
                ZStack {
                    Theme.track
                    Image(systemName: "music.note")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

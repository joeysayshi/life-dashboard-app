import SwiftUI
import Combine

/// Spotify on the Mac: what's playing, the controls, and what was played recently.
struct MusicScreen: View {
    @StateObject private var feed = Feed<MusicDTO>("music.get", every: 2.5)

    @State private var volume: Double = 50
    @State private var draggingVolume = false
    @State private var scrub: Double = 0
    @State private var scrubbing = false
    @State private var received = Date()
    @State private var now = Date()
    private let tick = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ConnectionStrip()
                    if let music = feed.value {
                        content(music)
                    } else {
                        Loading(problem: feed.hasLoaded ? feed.problem : nil)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .pageWash()
            .navigationTitle("Music")
            .refreshable { await feed.refresh() }
        }
        .polling(feed)
        .onChange(of: feed.value?.track) { _, track in
            received = Date()
            now = Date()
            if let track {
                if !draggingVolume { volume = Double(track.volume) }
                if !scrubbing { scrub = track.position }
            }
        }
        .onReceive(tick) { date in
            now = date
        }
    }

    @ViewBuilder
    private func content(_ music: MusicDTO) -> some View {
        switch music.status {
        case "notConnected":
            Card {
                Hint(symbol: "music.note", title: "Connect Spotify",
                     message: "Life Dashboard controls the Spotify app on your \(Words.computer). The \(Words.computer) will ask once whether to allow it.")
                Button("Connect Spotify") {
                    send("connect")
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
            }
        case "denied":
            Card {
                Hint(symbol: "hand.raised.fill", title: "The \(Words.computer) is blocking this",
                     message: "On your Mac, open System Settings, Privacy & Security, Automation, and let Life Dashboard control Spotify.")
            }
        case "notRunning":
            Card {
                Hint(symbol: "music.note", title: "Spotify isn't open", message: "Open it on your \(Words.computer) to see what's playing.")
                Button("Open Spotify on the \(Words.computer)") {
                    send("open")
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
            }
        default:
            if let track = music.track {
                player(track)
            } else {
                Card {
                    Hint(symbol: "music.note", title: "Nothing queued", message: "Spotify is open on your \(Words.computer) but nothing is playing.")
                    Button("Play") {
                        send("play")
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        if !music.recent.isEmpty {
            Card(title: "Recently played") {
                ForEach(music.recent.prefix(12)) { play in
                    HStack(spacing: 12) {
                        Artwork(url: play.artworkURL, size: 40, corner: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(play.name)
                                .lineLimit(1)
                            Text(play.artist)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func position(_ track: TrackDTO) -> Double {
        if scrubbing { return scrub }
        guard track.playing else { return track.position }
        return min(track.duration, track.position + now.timeIntervalSince(received))
    }

    private func player(_ track: TrackDTO) -> some View {
        Card {
            Artwork(url: track.artworkURL, size: nil, corner: 14)
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)

            VStack(alignment: .leading, spacing: 2) {
                Text(track.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                Text(track.artist)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(track.album)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            VStack(spacing: 2) {
                Slider(value: Binding(
                    get: { position(track) },
                    set: { scrub = $0 }
                ), in: 0...max(1, track.duration)) { editing in
                    scrubbing = editing
                    if !editing {
                        send("seek", .number(scrub))
                    }
                }
                HStack {
                    Text(TimeText.clock(position(track).rounded(.down)))
                    Spacer()
                    Text(TimeText.clock(track.duration.rounded(.down)))
                }
                .font(.stat(12, weight: .medium))
                .foregroundStyle(.secondary)
            }

            HStack {
                control("shuffle", active: track.shuffling, size: 17) {
                    send("shuffle", .bool(!track.shuffling))
                }
                Spacer()
                control("backward.fill", size: 24) {
                    send("previous")
                }
                Spacer()
                Button {
                    Haptics.tap()
                    feed.adjust { $0.track?.playing.toggle() }
                    send("toggle")
                } label: {
                    Image(systemName: track.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 66, height: 66)
                        .background(Circle().fill(Color.accentColor))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(track.playing ? "Pause" : "Play")
                Spacer()
                control("forward.fill", size: 24) {
                    send("next")
                }
                Spacer()
                control("repeat", active: track.repeating, size: 17) {
                    send("repeat", .bool(!track.repeating))
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(.secondary)
                Slider(value: $volume, in: 0...100, step: 1) { editing in
                    draggingVolume = editing
                    if !editing {
                        send("volume", .number(volume.rounded()))
                    }
                }
                Image(systemName: "speaker.wave.3.fill")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func control(_ symbol: String, active: Bool = false, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(symbol.replacingOccurrences(of: ".fill", with: ""))
    }

    private func send(_ action: String, _ value: JSONValue? = nil) {
        var params: [String: JSONValue] = ["action": .string(action)]
        if let value { params["value"] = value }
        Task { await feed.send("music.do", params, timeout: 30) }
    }
}

/// Album art from Spotify's own address, with a quiet placeholder while it loads.
struct Artwork: View {
    var url: String
    var size: CGFloat?
    var corner: CGFloat

    var body: some View {
        AsyncImage(url: URL(string: url)) { phase in
            if let image = phase.image {
                image
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Palette.track
                    Image(systemName: "music.note")
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

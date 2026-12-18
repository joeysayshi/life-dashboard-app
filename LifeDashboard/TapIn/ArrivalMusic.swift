import SwiftUI
import AppKit
import Combine

/// Arrival music: when you tap in, a Spotify playlist (or album, song, or whatever Spotify last
/// played) starts by itself, and Spotify can pause when you leave. It drives the Spotify app on this
/// Mac through AppleScript, the same way the Music screen does, so nothing new goes online.
/// Off until switched on, on the Tap In screen. It never touches the lock or any of Tap In's checks:
/// it only listens for "home" and "away" and reacts after the fact.
@MainActor
final class ArrivalMusic: ObservableObject {
    static let shared = ArrivalMusic()

    /// Settings belong to this Mac, so they live in UserDefaults.
    private enum K {
        static let on = "arrival.on"
        static let uri = "arrival.uri"
        static let name = "arrival.name"
        static let shuffle = "arrival.shuffle"
        static let setVolume = "arrival.setVolume"
        static let volume = "arrival.volume"
        static let minAway = "arrival.minAway"
        static let hoursOnly = "arrival.hoursOnly"
        static let from = "arrival.from"
        static let until = "arrival.until"
        static let pauseOnLeave = "arrival.pauseOnLeave"
    }

    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on) } }
    /// What to play, as a Spotify address (spotify:playlist:…, album, track or artist).
    /// Empty means "carry on with whatever Spotify last played".
    @Published private(set) var uri: String
    /// Its name, for the panel. Empty with an empty uri.
    @Published private(set) var name: String
    @Published var shuffle: Bool { didSet { defaults.set(shuffle, forKey: K.shuffle) } }
    @Published var setsVolume: Bool { didSet { defaults.set(setsVolume, forKey: K.setVolume) } }
    /// Spotify's own volume (not the Mac's), 0 to 100.
    @Published var volume: Int { didSet { defaults.set(volume, forKey: K.volume) } }
    /// Only play when you've been out at least this many minutes (0 = every time).
    @Published var minAway: Int { didSet { defaults.set(minAway, forKey: K.minAway) } }
    /// Only play between these minutes of the day.
    @Published var hoursOnly: Bool { didSet { defaults.set(hoursOnly, forKey: K.hoursOnly) } }
    @Published var from: Int { didSet { defaults.set(from, forKey: K.from) } }
    @Published var until: Int { didSet { defaults.set(until, forKey: K.until) } }
    @Published var pauseOnLeave: Bool { didSet { defaults.set(pauseOnLeave, forKey: K.pauseOnLeave) } }

    /// What happened last time, in a few words ("Started Morning Mix at 9:04 am").
    @Published private(set) var lastResult: String? = nil
    @Published private(set) var isStarting = false

    private let defaults = UserDefaults.standard
    private var watching: AnyCancellable?
    private var pending: Task<Void, Never>?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            K.on: false, K.shuffle: false, K.setVolume: false, K.volume: 50,
            K.minAway: 10, K.hoursOnly: false, K.from: 7 * 60, K.until: 22 * 60, K.pauseOnLeave: false,
        ])
        isOn = d.bool(forKey: K.on)
        uri = d.string(forKey: K.uri) ?? ""
        name = d.string(forKey: K.name) ?? ""
        shuffle = d.bool(forKey: K.shuffle)
        setsVolume = d.bool(forKey: K.setVolume)
        volume = d.integer(forKey: K.volume)
        minAway = d.integer(forKey: K.minAway)
        hoursOnly = d.bool(forKey: K.hoursOnly)
        from = d.integer(forKey: K.from)
        until = d.integer(forKey: K.until)
        pauseOnLeave = d.bool(forKey: K.pauseOnLeave)
        // Read-only: reacts to Tap In's state, never changes it.
        watching = TapIn.shared.$state
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] state in
                Task { @MainActor in self?.stateChanged(state) }
            }
    }

    // MARK: Choosing what plays

    func choose(uri: String, name: String) {
        self.uri = uri
        self.name = name
        defaults.set(uri, forKey: K.uri)
        defaults.set(name, forKey: K.name)
    }

    /// Carry on with whatever Spotify last played.
    func useLastPlayed() { choose(uri: "", name: "") }

    /// Takes a Spotify link (open.spotify.com/playlist/…, with or without "?si=") or a spotify: address.
    /// Returns false if it isn't one.
    @discardableResult
    func useLink(_ text: String) -> Bool {
        guard let found = Self.address(from: text) else { return false }
        let known = SpotifyWeb.shared.playlists.first { $0.uri == found.uri }?.name
        choose(uri: found.uri, name: known ?? "A Spotify \(found.kind) from a link")
        return true
    }

    /// Uses the song Spotify is playing right now.
    func useCurrentSong() async {
        guard MacActions.isRunning("Spotify") else {
            lastResult = "Spotify isn't open, so there's no song to use."
            return
        }
        let result = await Shell.appleScript("""
        tell application "Spotify"
            if player state is stopped then return ""
            return (spotify url of current track) & "\u{1F}" & (name of current track) & "\u{1F}" & (artist of current track)
        end tell
        """, timeout: 8)
        let parts = result.text.components(separatedBy: "\u{1F}")
        guard result.ok, parts.count >= 3, parts[0].hasPrefix("spotify:track:") else {
            lastResult = "Couldn't read the song Spotify is playing."
            return
        }
        choose(uri: parts[0], name: "\(parts[1]) by \(parts[2])")
        lastResult = nil
    }

    /// "spotify:playlist:ID" from a link or an address, with the kind ("playlist").
    static func address(from text: String) -> (uri: String, kind: String)? {
        let kinds = ["playlist", "album", "track", "artist"]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("spotify:") {
            let parts = trimmed.split(separator: ":").map(String.init)
            guard parts.count == 3, kinds.contains(parts[1]), Self.isID(parts[2]) else { return nil }
            return (trimmed, parts[1])
        }
        guard let url = URL(string: trimmed), let host = url.host, host.hasSuffix("spotify.com") else { return nil }
        // Paths look like /playlist/ID or /intl-en/playlist/ID.
        let path = url.pathComponents.filter { $0 != "/" }
        guard let index = path.firstIndex(where: { kinds.contains($0) }), index + 1 < path.count,
              Self.isID(path[index + 1]) else { return nil }
        return ("spotify:\(path[index]):\(path[index + 1])", path[index])
    }

    private static func isID(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 40 && text.allSatisfy { $0.isLetter || $0.isNumber }
    }

    /// A word for what's chosen ("Playlist", "Album"…), for the panel.
    var kindWord: String {
        let parts = uri.split(separator: ":")
        guard parts.count == 3 else { return "Last played" }
        return parts[1].capitalized
    }

    var symbol: String {
        switch kindWord {
        case "Playlist": return "music.note.list"
        case "Album": return "square.stack"
        case "Track": return "music.note"
        case "Artist": return "music.mic"
        default: return "play.circle"
        }
    }

    // MARK: Coming and going

    private func stateChanged(_ state: TapIn.State) {
        pending?.cancel()
        pending = nil
        guard isOn, TapIn.shared.isOn else { return }
        if state == .home {
            if let reason = skipReason() {
                lastResult = reason
                return
            }
            // A moment for the tap-in chime to finish first.
            pending = Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, TapIn.shared.state == .home else { return }
                // If Joey is saying hello out loud, the music waits until he's finished.
                await SpokenGreeting.shared.waitUntilDone()
                guard !Task.isCancelled, TapIn.shared.state == .home else { return }
                await self.start(byHand: false)
            }
        } else if pauseOnLeave {
            pending = Task { @MainActor in await self.pause() }
        }
    }

    /// Why this arrival shouldn't start music, or nil to go ahead.
    private func skipReason() -> String? {
        if minAway > 0, let left = TapIn.shared.leftAt {
            let minutes = Int(Date().timeIntervalSince(left) / 60)
            if minutes < minAway {
                return "No music: you were only out for \(minutes) min (it waits for \(minAway))."
            }
        }
        if hoursOnly {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: Date())
            let now = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            // "From" later than "until" means the hours run past midnight.
            let inside = from <= until ? (now >= from && now < until) : (now >= from || now < until)
            if !inside { return "No music: it's outside your hours for arrival music." }
        }
        return nil
    }

    /// Starts the music. By hand (Play now) it plays even if something is already on.
    func start(byHand: Bool) async {
        guard !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        let spotify = SpotifyService.shared
        if !MacActions.isRunning("Spotify") {
            guard await openSpotify() else {
                lastResult = "Couldn't open Spotify. Is it installed on this Mac?"
                return
            }
        } else if !byHand {
            // Music already playing (from your phone through Connect, say) is left alone.
            let state = await Shell.appleScript("tell application \"Spotify\" to player state as string", timeout: 8)
            if state.ok, state.text == "playing" {
                lastResult = "Spotify was already playing when you got in, so it was left alone."
                return
            }
        }
        // Volume first, so it never starts loud.
        if setsVolume { await spotify.setVolume(volume) }
        if shuffle, !uri.isEmpty { await spotify.setShuffling(true) }
        var played = await playChoice()
        if !played {
            // Spotify that has only just opened sometimes needs another moment.
            try? await Task.sleep(for: .seconds(2))
            played = await playChoice()
        }
        guard played else {
            lastResult = spotify.problem ?? "Spotify didn't start playing."
            return
        }
        // Spotify starts a playlist at its first song even with shuffle on, so skip to a shuffled one.
        if shuffle, uri.hasPrefix("spotify:playlist:") || uri.hasPrefix("spotify:album:") {
            await spotify.next()
        }
        let what = name.isEmpty ? "what Spotify last played" : name
        lastResult = "Started \(what) at \(Date().formatted(date: .omitted, time: .shortened))."
    }

    /// Plays the chosen playlist (or whatever Spotify last played).
    private func playChoice() async -> Bool {
        if uri.isEmpty { return await SpotifyService.shared.play() }
        return await SpotifyService.shared.play(uri: uri)
    }

    /// Pauses Spotify, only if it's open (never opens it just to pause).
    private func pause() async {
        guard MacActions.isRunning("Spotify") else { return }
        let result = await Shell.appleScript("tell application \"Spotify\" to pause", timeout: 8)
        if result.ok { lastResult = "Paused Spotify when you left at \(Date().formatted(date: .omitted, time: .shortened))." }
    }

    /// Opens Spotify in the background (the welcome screen stays in front) and waits for it.
    private func openSpotify() async -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") else { return false }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: app, configuration: config, completionHandler: nil)
        for _ in 0..<30 {
            if MacActions.isRunning("Spotify") { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        guard MacActions.isRunning("Spotify") else { return false }
        // A little longer for it to be ready to take commands.
        try? await Task.sleep(for: .seconds(3))
        return true
    }
}

/// The Arrival music panel on the Tap In screen.
struct ArrivalMusicPanel: View {
    @ObservedObject private var music = ArrivalMusic.shared
    @ObservedObject private var web = SpotifyWeb.shared
    @State private var showLink = false
    @State private var link = ""
    @State private var linkProblem = false

    var body: some View {
        Panel("Arrival music") {
            Toggle("Play music when I tap in", isOn: $music.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("Start Spotify when you tap in")
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                choice
                if showLink { linkField }
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Shuffle", isOn: $music.shuffle)
                        .disabled(music.uri.isEmpty)
                    HStack(spacing: 10) {
                        Toggle("Set Spotify's volume to", isOn: $music.setsVolume)
                        Slider(value: Binding(get: { Double(music.volume) }, set: { music.volume = Int($0) }),
                               in: 0...100, step: 5)
                            .frame(width: 160)
                            .disabled(!music.setsVolume)
                        Text("\(music.volume)%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Stepper(value: $music.minAway, in: 0...240, step: 5) {
                        Text(music.minAway == 0 ? "Every time I tap in"
                             : "Only when I've been out at least \(music.minAway) min")
                    }
                    HStack(spacing: 10) {
                        Toggle("Only between", isOn: $music.hoursOnly)
                        DatePicker("From", selection: timeBinding($music.from), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .disabled(!music.hoursOnly)
                        Text("and")
                        DatePicker("Until", selection: timeBinding($music.until), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .disabled(!music.hoursOnly)
                    }
                    Toggle("Pause Spotify when I leave", isOn: $music.pauseOnLeave)
                }
                .disabled(!music.isOn)
                .opacity(music.isOn ? 1 : 0.55)
                Text(music.lastResult ?? "If something is already playing when you get in, it's left alone. This uses the Spotify app on this Mac; the first time, macOS asks to let Life Dashboard control Spotify.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            // Your playlists for the menu, if you've signed in to Spotify on the Music screen.
            if web.isSignedIn, web.playlists.isEmpty {
                Task { await web.loadAll() }
            }
        }
    }

    private var choice: some View {
        HStack(spacing: 12) {
            Image(systemName: music.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0x1DB954)))
            VStack(alignment: .leading, spacing: 2) {
                Text(music.name.isEmpty ? "Whatever Spotify last played" : music.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Text(music.kindWord)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                if !web.playlists.isEmpty {
                    Section("Your playlists") {
                        ForEach(web.playlists.prefix(40)) { playlist in
                            Button(playlist.name) { music.choose(uri: playlist.uri, name: playlist.name) }
                        }
                    }
                }
                Button("Use the song playing now") { Task { await music.useCurrentSong() } }
                Button("Paste a Spotify link…") {
                    link = ""
                    linkProblem = false
                    showLink = true
                }
                Divider()
                Button("Whatever Spotify last played") { music.useLastPlayed() }
            } label: {
                Label("Choose", systemImage: "music.note.list")
            }
            .fixedSize()
            .help(web.isSignedIn ? "Pick what plays when you tap in"
                  : "Pick what plays. Sign in to Spotify on the Music screen to list your playlists here.")
            Button {
                Task { await music.start(byHand: true) }
            } label: {
                if music.isStarting {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Play now", systemImage: "play.fill")
                }
            }
            .disabled(music.isStarting)
            .help("Try it: start the arrival music now")
        }
    }

    private var linkField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("https://open.spotify.com/playlist/…", text: $link)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(useLink)
                Button("Use", action: useLink)
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Cancel") { showLink = false }
            }
            Text(linkProblem ? "That isn't a Spotify playlist, album, song or artist link."
                 : "In Spotify, click ··· on a playlist, then Share, Copy link to playlist.")
                .font(.callout)
                .foregroundStyle(linkProblem ? Theme.warn : Color.secondary)
        }
    }

    private func useLink() {
        if music.useLink(link) {
            showLink = false
            linkProblem = false
        } else {
            linkProblem = true
        }
    }

    private func timeBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(minutes.wrappedValue * 60)) },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}

import SwiftUI

struct NowPlaying: Equatable {
    var trackID: String
    var name: String
    var artist: String
    var album: String
    var artworkURL: String
    /// Seconds
    var duration: Double
    var position: Double
    var isPlaying: Bool
    var volume: Int
    var shuffling: Bool
    var repeating: Bool
}

/// Controls the Spotify desktop app through its own AppleScript dictionary, the same way
/// Jarvis and joey-server did. No Spotify account sign-in or API key is involved.
final class SpotifyService: ObservableObject {
    static let shared = SpotifyService()

    enum Status: Equatable {
        case notConnected       // the user hasn't opened Music yet, so nothing has been asked of Spotify
        case notRunning
        case stopped
        case active
        case denied             // macOS Automation permission was refused
    }

    @Published private(set) var status: Status = .notConnected
    @Published private(set) var now: NowPlaying? = nil

    private var timer: Timer?
    private var watchers = 0
    private var lastLoggedTrack = ""
    private var isRefreshing = false
    private let separator = "\u{1F}"

    private var connected: Bool {
        get { UserDefaults.standard.bool(forKey: "spotifyConnected") }
        set { UserDefaults.standard.set(newValue, forKey: "spotifyConnected") }
    }

    private init() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, self.connected else { return }
            Task { await self.refresh() }
        }
        if connected {
            status = .notRunning
            Task { await refresh() }
        }
    }

    /// First use asks macOS for permission to control Spotify.
    func connect() {
        connected = true
        Task { await refresh() }
    }

    var isConnected: Bool { connected }

    /// Views call this while they are on screen so the position keeps moving.
    func attach() {
        watchers += 1
        guard timer == nil else { return }
        let ticker = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, self.connected else { return }
            Task { await self.refresh() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    func detach() {
        watchers = max(0, watchers - 1)
        if watchers == 0 {
            timer?.invalidate()
            timer = nil
        }
    }

    @MainActor
    func refresh() async {
        guard connected, !isRefreshing else { return }
        guard MacActions.isRunning("Spotify") else {
            status = .notRunning
            now = nil
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }

        let sep = Shell.quoted(separator)
        let script = """
        tell application "Spotify"
            set s to player state as string
            if s is "stopped" then return "stopped"
            set t to current track
            return s & \(sep) & (id of t) & \(sep) & (name of t) & \(sep) & (artist of t) & \(sep) & (album of t) & \(sep) & (artwork url of t) & \(sep) & (duration of t) & \(sep) & (player position) & \(sep) & (sound volume) & \(sep) & (shuffling) & \(sep) & (repeating)
        end tell
        """
        let result = await Shell.appleScript(script, timeout: 8)
        if !result.ok {
            if result.error.contains("-1743") || result.error.lowercased().contains("not authorized") {
                status = .denied
            }
            return
        }
        if result.text == "stopped" {
            status = .stopped
            now = nil
            return
        }
        let parts = result.text.components(separatedBy: separator)
        guard parts.count >= 11 else { return }
        let number: (String) -> Double = { Double($0.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let playing = NowPlaying(
            trackID: parts[1],
            name: parts[2],
            artist: parts[3],
            album: parts[4],
            artworkURL: parts[5],
            duration: number(parts[6]) / 1000,
            position: number(parts[7]),
            isPlaying: parts[0] == "playing",
            volume: Int(number(parts[8])),
            shuffling: parts[9] == "true",
            repeating: parts[10] == "true"
        )
        status = .active
        if now != playing { now = playing }

        if playing.isPlaying, playing.trackID != lastLoggedTrack, !playing.trackID.isEmpty {
            lastLoggedTrack = playing.trackID
            let store = AppStore.shared
            // The same track restarting within a few minutes isn't a new listen.
            if let last = store.data.plays.last, last.trackID == playing.trackID,
               Date().timeIntervalSince(last.date) < playing.duration {
                return
            }
            store.data.plays.append(TrackPlay(
                trackID: playing.trackID, name: playing.name, artist: playing.artist, album: playing.album,
                artworkURL: playing.artworkURL, seconds: Int(playing.duration), date: Date()
            ))
            if store.data.plays.count > 2000 {
                store.data.plays.removeFirst(store.data.plays.count - 2000)
            }
        }
    }

    // MARK: Controls

    /// Why the last control didn't work, in words for the person. Cleared by the next one that does.
    @Published private(set) var problem: String? = nil

    /// A refresh already under way began before the command, so wait for it and then ask again:
    /// what's shown afterwards must be Spotify's state after the change, not before.
    @MainActor
    private func refreshAfterChange() async {
        var waited = 0
        while isRefreshing, waited < 60 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            waited += 1
        }
        await refresh()
    }

    @MainActor
    private func fail(_ message: String) -> Bool {
        if problem != message { problem = message }
        return false
    }

    @MainActor
    private func tell(_ command: String) async -> Bool {
        connected = true
        let result = await Shell.appleScript("tell application \"Spotify\" to \(command)", timeout: 8)
        await refreshAfterChange()
        if result.ok {
            if problem != nil { problem = nil }
            return true
        }
        if result.error.contains("-1743") || result.error.lowercased().contains("not authorized") {
            return fail("macOS is blocking Life Dashboard from controlling Spotify. Allow it in System Settings, under Privacy & Security, Automation.")
        }
        return fail("Spotify didn't respond to that.")
    }

    /// Spotify accepts some settings without applying them, so the result is read back.
    @MainActor
    private func confirm(_ applied: @autoclosure () -> Bool, otherwise message: String) async -> Bool {
        if applied() { return true }
        try? await Task.sleep(nanoseconds: 500_000_000)
        await refreshAfterChange()
        return applied() ? true : fail(message)
    }

    @MainActor @discardableResult func play() async -> Bool { await tell("play") }
    @MainActor @discardableResult func pause() async -> Bool { await tell("pause") }
    @MainActor @discardableResult func toggle() async -> Bool { await tell("playpause") }
    @MainActor @discardableResult func next() async -> Bool {
        // While an area's saved songs play as a mix (Services/FocusMusicMix.swift), next is the mix's next song.
        if let skip = Self.nextOverride, await skip() { return true }
        return await tell("next track")
    }

    /// Set while a mix of saved songs plays (Services/FocusMusicMix.swift): next() asks it first,
    /// and play(uri:) tells it, so the mix stops when something else is put on.
    @MainActor static var nextOverride: (@MainActor () async -> Bool)?
    @MainActor static var willPlay: (@MainActor (String) -> Void)?
    @MainActor @discardableResult func previous() async -> Bool { await tell("previous track") }

    @MainActor @discardableResult func seek(to seconds: Double) async -> Bool {
        await tell("set player position to \(Int(max(0, seconds)))")
    }

    @MainActor @discardableResult func setVolume(_ level: Int) async -> Bool {
        await tell("set sound volume to \(min(100, max(0, level)))")
    }

    @MainActor @discardableResult func setShuffling(_ on: Bool) async -> Bool {
        guard await tell("set shuffling to \(on ? "true" : "false")") else { return false }
        return await confirm(now == nil || now?.shuffling == on,
                             otherwise: "Spotify didn't switch shuffle \(on ? "on" : "off"). It doesn't always allow that from outside the app, so change it in Spotify itself.")
    }

    @MainActor @discardableResult func setRepeating(_ on: Bool) async -> Bool {
        guard await tell("set repeating to \(on ? "true" : "false")") else { return false }
        return await confirm(now == nil || now?.repeating == on,
                             otherwise: "Spotify didn't switch repeat \(on ? "on" : "off"). It doesn't always allow that from outside the app, so change it in Spotify itself.")
    }

    /// Plays a Spotify URI such as spotify:track:… or spotify:playlist:…
    @MainActor @discardableResult func play(uri: String) async -> Bool {
        guard uri.hasPrefix("spotify:") else { return false }
        Self.willPlay?(uri)
        return await tell("play track \(Shell.quoted(uri))")
    }

    /// Opens Spotify's own search for a query (finding and choosing stays in Spotify).
    func search(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "spotify:search:\(encoded)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// A one-line description for Joey.
    var summary: String {
        switch status {
        case .notConnected: return "Spotify hasn't been connected in Life Dashboard yet."
        case .notRunning: return "Spotify isn't open."
        case .denied: return "macOS is blocking Life Dashboard from controlling Spotify."
        case .stopped: return "Spotify is open but nothing is queued."
        case .active:
            guard let now else { return "Spotify is open." }
            return "\(now.isPlaying ? "Playing" : "Paused on") \(now.name) by \(now.artist), from \(now.album)."
        }
    }
}

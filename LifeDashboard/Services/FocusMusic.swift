import SwiftUI
import AppKit
import Combine

// MARK: - Music while focusing

/// Music while focusing: when a focus block starts, a Spotify playlist (or album, song, artist, or
/// whatever Spotify last played) starts by itself. Pausing the block pauses the music and resuming
/// carries on; when the block ends, is finished early or thrown away, the music pauses again.
/// Music that was already playing when the block started is left alone, and then it's never paused
/// either, because it wasn't ours. It drives the Spotify app on this Mac through AppleScript, the same
/// way Arrival music and the Music screen do, so nothing new goes online.
/// Off by default. Mac-only settings in UserDefaults (focusMusic.*). It only reads the focus timer;
/// it never starts, stops or changes a block, and it does nothing while Tap In is Away.
@MainActor
final class FocusMusic: ObservableObject {
    static let shared = FocusMusic()

    private enum K {
        static let on = "focusMusic.on"
        static let uri = "focusMusic.uri"
        static let name = "focusMusic.name"
        static let shuffle = "focusMusic.shuffle"
        static let setVolume = "focusMusic.setVolume"
        static let volume = "focusMusic.volume"
        static let pauseWithBlock = "focusMusic.pauseWithBlock"
        static let pauseAtEnd = "focusMusic.pauseAtEnd"
        static let last = "focusMusic.last"
    }

    @Published var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: K.on)
            // Switching off mid-block leaves the music playing; it just stops being ours.
            if !isOn { startedByUs = false; pausedByUs = false }
            note(isOn ? "Switched on. It starts with your next focus block." : "Switched off.")
        }
    }
    /// What to play, as a Spotify address (spotify:playlist:…, album, track or artist).
    /// Empty means "carry on with whatever Spotify last played".
    @Published private(set) var uri: String
    @Published private(set) var name: String
    @Published var shuffle: Bool { didSet { defaults.set(shuffle, forKey: K.shuffle) } }
    @Published var setsVolume: Bool { didSet { defaults.set(setsVolume, forKey: K.setVolume) } }
    /// Spotify's own volume (not the Mac's), 0 to 100.
    @Published var volume: Int { didSet { defaults.set(volume, forKey: K.volume) } }
    /// Pause the music while the block is paused, and carry on when it resumes.
    @Published var pauseWithBlock: Bool { didSet { defaults.set(pauseWithBlock, forKey: K.pauseWithBlock) } }
    /// Pause the music when the block ends.
    @Published var pauseAtEnd: Bool { didSet { defaults.set(pauseAtEnd, forKey: K.pauseAtEnd) } }

    /// What happened last time, in a few words, for the panel's footer.
    @Published private(set) var last: String?
    @Published private(set) var isStarting = false
    /// True while the music playing is the music this started for the running block.
    @Published private(set) var startedByUs = false
    /// True while the music is paused because the block is paused.
    @Published private(set) var pausedByUs = false
    /// True while you paused the block's music yourself (the menu bar panel's pause button), so
    /// resuming the block after a pause doesn't start it again behind your back.
    @Published private(set) var heldByHand = false
    /// The name of what started for this block, for the menu bar panel ("Lo-fi beats").
    @Published private(set) var playingName = ""
    /// The area whose own music is playing for this block (nil when it's the main choice).
    @Published private(set) var playingArea: LifeArea?
    /// The Spotify address playing for this block, so an area change only switches when it differs.
    private var playingURI = ""
    /// What to play: a Spotify address (empty = whatever Spotify last played) and a name.
    struct Pick { var uri: String; var name: String; var area: LifeArea? }

    private let defaults = UserDefaults.standard
    private var watching: AnyCancellable?
    private var watchingArea: AnyCancellable?
    private var pending: Task<Void, Never>?
    /// A switch to another area's music, waiting a moment (kept apart from start and pause).
    private var areaSwitch: Task<Void, Never>?

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            K.on: false, K.shuffle: false, K.setVolume: false, K.volume: 40,
            K.pauseWithBlock: true, K.pauseAtEnd: true,
        ])
        isOn = d.bool(forKey: K.on)
        uri = d.string(forKey: K.uri) ?? ""
        name = d.string(forKey: K.name) ?? ""
        shuffle = d.bool(forKey: K.shuffle)
        setsVolume = d.bool(forKey: K.setVolume)
        volume = d.integer(forKey: K.volume)
        pauseWithBlock = d.bool(forKey: K.pauseWithBlock)
        pauseAtEnd = d.bool(forKey: K.pauseAtEnd)
        last = d.string(forKey: K.last)

        // Follows the focus timer (only read). The first value is skipped, so a block that's
        // already running when the app opens (after an update) doesn't start the music again.
        let timer = FocusTimer.shared
        watching = Publishers.CombineLatest(timer.$phase, timer.$status)
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            .dropFirst()
            .sink { pair in
                Task { @MainActor in FocusMusic.shared.timerChanged(phase: pair.0, status: pair.1) }
            }
        // Music for each area: picking another area for the running block can change the music.
        watchingArea = timer.$area
            .removeDuplicates()
            .dropFirst()
            .sink { _ in
                Task { @MainActor in FocusMusic.shared.areaChanged() }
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

    /// Takes a Spotify link or spotify: address (same rules as Arrival music). False if it isn't one.
    @discardableResult
    func useLink(_ text: String) -> Bool {
        guard let found = ArrivalMusic.address(from: text) else { return false }
        let known = SpotifyWeb.shared.playlists.first { $0.uri == found.uri }?.name
        choose(uri: found.uri, name: known ?? "A Spotify \(found.kind) from a link")
        return true
    }

    /// Uses the same choice as Arrival music.
    func useArrivalChoice() {
        let arrival = ArrivalMusic.shared
        choose(uri: arrival.uri, name: arrival.name)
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

    /// One line for the panel: what happens with the next block.
    var headline: String {
        guard isOn else { return "Off" }
        if startedByUs { return pausedByUs ? "Paused with the block" : "Playing for this block" }
        return "Your next focus block starts " + (name.isEmpty ? "whatever Spotify last played" : name)
            + (FocusMusicAreas.shared.hasAny ? ", or its area's music" : "")
    }

    // MARK: Following the timer

    private func timerChanged(phase: FocusTimer.Phase, status: FocusTimer.Status) {
        guard isOn else { return }
        // Any waiting switch to another area's music is dropped when the block changes.
        areaSwitch?.cancel()
        let inFocus = phase == .focus
        switch (inFocus, status) {
        case (true, .running):
            if pausedByUs {
                // The block carried on after a pause, so the music does too (unless you'd paused it yourself).
                pausedByUs = false
                if heldByHand { return }
                pending?.cancel()
                pending = Task { @MainActor in
                    if MacActions.isRunning("Spotify"), await SpotifyService.shared.play() {
                        self.note("Carried on with the block.")
                    }
                }
            } else if !startedByUs {
                // A new block. Never while Tap In is Away (nobody's at the desk to hear it).
                if TapIn.shared.isOn && TapIn.shared.state == .away { return }
                pending?.cancel()
                pending = Task { @MainActor in await self.start(byHand: false) }
            }
        case (true, .paused):
            guard startedByUs, pauseWithBlock, !pausedByUs else { return }
            pausedByUs = true
            pending?.cancel()
            pending = Task { @MainActor in
                if await self.pauseSpotify() { self.note("Paused with the block.") }
            }
        default:
            // The block is over (finished, ended early, thrown away, or the break started).
            guard startedByUs else { return }
            let wasPaused = pausedByUs
            let wasHeld = heldByHand
            let wasMix = FocusMusicAreas.isSavedSongs(playingURI)
            let mixArea = playingArea
            startedByUs = false
            pausedByUs = false
            heldByHand = false
            playingArea = nil
            playingURI = ""
            playingName = ""
            // The block played its area's saved songs: stop the mix with the block.
            if wasMix, pauseAtEnd, FocusMusicMix.shared.isPlaying(mixArea) {
                if wasPaused || wasHeld {
                    // The music is already paused; just stop following it.
                    FocusMusicMix.shared.release("The block ended, so the mix of saved songs stopped.")
                    return
                }
                pending?.cancel()
                pending = Task { @MainActor in
                    await FocusMusicMix.shared.stop()
                    self.note("Block over, so the saved songs stopped.")
                }
                return
            }
            guard pauseAtEnd, !wasPaused, !wasHeld else {
                if !pauseAtEnd { note("Block over; the music was left playing.") }
                return
            }
            pending?.cancel()
            pending = Task { @MainActor in
                if await self.pauseSpotify() { self.note("Block over, so the music was paused.") }
            }
        }
    }

    /// What a block plays: its area's own music when it has some (Music for each area), otherwise
    /// the main choice.
    private func pickForBlock() -> Pick {
        let area = FocusTimer.shared.area
        if let own = FocusMusicAreas.shared.choice(for: area) {
            if FocusMusicAreas.isSavedSongs(own.uri) {
                // The area's saved songs (Services/FocusMusicAreaSongs.swift); none saved yet means the main choice.
                if let area, !FocusMusicSaved.shared.list(for: area).isEmpty {
                    return Pick(uri: own.uri, name: FocusMusicAreas.savedSongsName(for: area), area: area)
                }
            } else {
                return Pick(uri: own.uri, name: own.name, area: area)
            }
        }
        return Pick(uri: uri, name: name, area: nil)
    }

    /// Plays one area's music now (its play button in the panel). Not treated as the block's music.
    func tryArea(_ area: LifeArea) async {
        guard let own = FocusMusicAreas.shared.choices[area] else { return }
        let shown = FocusMusicAreas.isSavedSongs(own.uri) ? FocusMusicAreas.savedSongsName(for: area) : own.name
        await start(byHand: true, pick: Pick(uri: own.uri, name: shown, area: area))
    }

    /// The running block's area was changed: switch to the new area's music if it's different.
    /// Only while this started the music, the block is running (not paused) and the switch is on.
    /// evenIfNotFollowing: also when "change the music with the area" is off (the area's music itself was just changed).
    private func areaChanged(evenIfNotFollowing: Bool = false) {
        guard isOn, startedByUs, !pausedByUs, !heldByHand,
              evenIfNotFollowing || FocusMusicAreas.shared.followsArea else { return }
        areaSwitch?.cancel()
        areaSwitch = Task { @MainActor in
            // A moment's wait, so clicking through the area menu doesn't hop between playlists.
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            let timer = FocusTimer.shared
            guard self.isOn, self.startedByUs, !self.pausedByUs, !self.heldByHand,
                  timer.phase == .focus, timer.status == .running else { return }
            let pick = self.pickForBlock()
            // Nothing to switch to (no own music and the main choice is "last played"), or the same music.
            // Saved songs share one stand-in address, so for them the area has to match too.
            let same = pick.uri == self.playingURI
                && (!FocusMusicAreas.isSavedSongs(pick.uri) || pick.area == self.playingArea)
            guard !pick.uri.isEmpty, !same, MacActions.isRunning("Spotify") else { return }
            if FocusMusicAreas.isSavedSongs(pick.uri) {
                // The new area's saved songs, as a mix.
                guard await FocusMusicMix.shared.play(area: pick.area) else { return }
            } else {
                let spotify = SpotifyService.shared
                if self.shuffle { await spotify.setShuffling(true) }
                guard await spotify.play(uri: pick.uri) else { return }
                if self.shuffle, pick.uri.hasPrefix("spotify:playlist:") || pick.uri.hasPrefix("spotify:album:") {
                    await spotify.next()
                }
            }
            self.playingURI = pick.uri
            self.playingArea = pick.area
            self.playingName = pick.name
            let areaWord = timer.area.map { " for \($0.title)" } ?? ""
            self.note("Switched to \(pick.name)\(areaWord).")
        }
    }

    /// The running block's area just got different music (the "Use your saved Mind songs?" line under
    /// the timer, Views/Today/FocusTimerAreaMusicHint.swift): switch to it now if this block's music is
    /// playing. Does nothing when the block has no music of its own playing.
    func useBlockAreaMusicNow() { areaChanged(evenIfNotFollowing: true) }

    /// Starts the music. By hand (Try it) it plays even if something is already on, and isn't
    /// treated as the block's music.
    func start(byHand: Bool, pick given: Pick? = nil) async {
        guard !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        let spotify = SpotifyService.shared
        if !MacActions.isRunning("Spotify") {
            guard await openSpotify() else {
                note("Couldn't open Spotify. Is it installed on this Mac?")
                return
            }
        } else if !byHand {
            // Music already playing is left alone (and so never paused by the block either).
            let state = await Shell.appleScript("tell application \"Spotify\" to player state as string", timeout: 8)
            if state.ok, state.text == "playing" {
                note("Spotify was already playing when the block started, so it was left alone.")
                return
            }
        }
        // Still a block running? (It might have been stopped while Spotify opened.)
        if !byHand {
            let timer = FocusTimer.shared
            guard isOn, timer.phase == .focus, timer.status == .running else { return }
        }
        // The block's area is read now, so an area picked just as the block started still counts.
        let pick = given ?? (byHand ? Pick(uri: uri, name: name, area: nil) : pickForBlock())
        // Volume first, so it never starts loud.
        if setsVolume { await spotify.setVolume(volume) }
        // Saved songs play as a mix with its own shuffle, so Spotify's shuffle and skip are left out.
        let savedSongs = FocusMusicAreas.isSavedSongs(pick.uri)
        if shuffle, !pick.uri.isEmpty, !savedSongs { await spotify.setShuffling(true) }
        var played = await playChoice(pick.uri, area: pick.area)
        if !played, !savedSongs {
            // Spotify that has only just opened sometimes needs another moment.
            try? await Task.sleep(for: .seconds(2))
            played = await playChoice(pick.uri, area: pick.area)
        }
        guard played else {
            note(savedSongs ? (FocusMusicMix.shared.last ?? "The saved songs didn't start.")
                 : (spotify.problem ?? "Spotify didn't start playing."))
            return
        }
        // Spotify starts a playlist at its first song even with shuffle on, so skip to a shuffled one.
        if shuffle, !savedSongs, pick.uri.hasPrefix("spotify:playlist:") || pick.uri.hasPrefix("spotify:album:") {
            await spotify.next()
        }
        if !byHand {
            startedByUs = true
            heldByHand = false
            playingArea = pick.area
            playingURI = pick.uri
            playingName = pick.name
        }
        let what = pick.name.isEmpty ? "what Spotify last played" : pick.name
        let areaWord = pick.area.map { " for \($0.title)" } ?? ""
        note("Started \(what)\(areaWord) at \(Date().formatted(date: .omitted, time: .shortened)).")
    }

    // MARK: From the menu bar panel

    /// Pauses the block's music by hand. The block keeps running; only the music stops.
    func holdByHand(saying text: String = "Music paused from the menu bar; the block carries on.") async {
        guard startedByUs, !heldByHand else { return }
        if await pauseSpotify() {
            heldByHand = true
            note(text)
        }
    }

    /// Carries on with the block's music after pausing it by hand.
    func carryOnByHand(saying text: String = "Music carried on from the menu bar.") async {
        guard startedByUs, heldByHand || pausedByUs, MacActions.isRunning("Spotify") else { return }
        if await SpotifyService.shared.play() {
            heldByHand = false
            pausedByUs = false
            note(text)
        }
    }

    /// Skips to the next song of the block's music.
    func skipByHand() async {
        guard startedByUs, MacActions.isRunning("Spotify") else { return }
        _ = await SpotifyService.shared.next()
        // Skipping starts the next song, so the music is playing again.
        if heldByHand || pausedByUs { heldByHand = false; pausedByUs = false }
    }

    private func playChoice(_ address: String, area: LifeArea?) async -> Bool {
        // An area's saved songs play one after another as a mix (Services/FocusMusicMix.swift).
        if FocusMusicAreas.isSavedSongs(address) { return await FocusMusicMix.shared.play(area: area) }
        if address.isEmpty { return await SpotifyService.shared.play() }
        return await SpotifyService.shared.play(uri: address)
    }

    /// Pauses Spotify, only if it's open (never opens it just to pause).
    private func pauseSpotify() async -> Bool {
        guard MacActions.isRunning("Spotify") else { return false }
        let result = await Shell.appleScript("tell application \"Spotify\" to pause", timeout: 8)
        return result.ok
    }

    /// Opens Spotify in the background (your work stays in front) and waits for it.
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

    private func note(_ text: String) {
        last = text
        defaults.set(text, forKey: K.last)
    }
}

// MARK: - Focus screen

/// "Music while focusing" on the Focus screen, under "Quiet the Mac while focusing".
struct FocusMusicPanel: View {
    @ObservedObject private var music = FocusMusic.shared
    @ObservedObject private var web = SpotifyWeb.shared
    @ObservedObject private var arrival = ArrivalMusic.shared
    @ObservedObject private var areas = FocusMusicAreas.shared
    @State private var showLink = false
    @State private var link = ""
    @State private var linkProblem = false

    var body: some View {
        Panel("Music while focusing") {
            Toggle("Music while focusing", isOn: $music.isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("Start Spotify when a focus block starts, and pause it when the block ends")
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                choice
                if showLink { linkField }
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Shuffle", isOn: $music.shuffle)
                        .disabled(music.uri.isEmpty && !areas.hasAny)
                    HStack(spacing: 10) {
                        Toggle("Set Spotify's volume to", isOn: $music.setsVolume)
                        Slider(value: Binding(get: { Double(music.volume) }, set: { music.volume = Int($0) }),
                               in: 0...100, step: 5)
                            .frame(maxWidth: 160)
                            .disabled(!music.setsVolume)
                        Text("\(music.volume)%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Toggle("Pause the music when I pause the block", isOn: $music.pauseWithBlock)
                        .help("Resuming the block carries on with the music")
                    Toggle("Pause the music when the block ends", isOn: $music.pauseAtEnd)
                    FocusMusicAreasSection()
                    // The "Playing for this block" card under the timer (Views/Today/FocusTimerMusic.swift).
                    FocusTimerMusicSettings()
                    // "Use your saved Mind songs?" under the timer (Views/Today/FocusTimerAreaMusicHint.swift).
                    FocusTimerAreaMusicHintSettings()
                    // Ask Joey about the block's music (Services/FocusMusicJoey.swift).
                    FocusMusicJoeySettings()
                    // What played in each block, for Joey and "Songs that kept you going" (Services/FocusMusicPlayed.swift).
                    FocusMusicPlayedSettings()
                    // The most replayed songs this week, under "Songs that kept you going" (Services/FocusMusicWeekly.swift).
                    FocusMusicWeeklySettings()
                    // Ask Joey to set an area's music (Services/FocusMusicAreasJoey.swift).
                    FocusMusicAreasJoeySettings()
                }
                .disabled(!music.isOn)
                .opacity(music.isOn ? 1 : 0.55)
                Text(music.last ?? "If something is already playing when a block starts, it's left alone and never paused. This uses the Spotify app on this Mac; settings stay on this Mac.")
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
            Image(systemName: music.startedByUs ? "headphones" : music.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0x1DB954)))
            VStack(alignment: .leading, spacing: 2) {
                Text(music.name.isEmpty ? "Whatever Spotify last played" : music.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Text(music.isOn ? "\(music.kindWord) · \(music.headline)" : music.kindWord)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Menu {
                if !web.playlists.isEmpty {
                    Section("Your playlists") {
                        ForEach(web.playlists.prefix(40)) { playlist in
                            Button(playlist.name) { music.choose(uri: playlist.uri, name: playlist.name) }
                        }
                    }
                }
                if !arrival.uri.isEmpty {
                    Button("Same as Arrival music (\(arrival.name))") { music.useArrivalChoice() }
                }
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
            .help(web.isSignedIn ? "Pick what plays while you focus"
                  : "Pick what plays. Sign in to Spotify on the Music screen to list your playlists here.")
            Button {
                Task { await music.start(byHand: true) }
            } label: {
                if music.isStarting {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Try it", systemImage: "play.fill")
                }
            }
            .disabled(music.isStarting)
            .help("Start the focus music now")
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
}

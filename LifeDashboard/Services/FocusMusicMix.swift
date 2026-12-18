import SwiftUI

// MARK: - Play an area's songs as a mix

/// "Play my Mind songs" (27 Nov): each area in "Songs that kept you going" (Focus screen, under
/// "Music while focusing") has a Play all button that plays that area's saved songs one after
/// another, as a small focus mix. Or tell Joey "play my Mind songs" (instant, no AI call) or ask
/// him for your focus mix (his focus_music tool, actions mix and stop_mix).
///
/// Spotify's AppleScript can only play one song at a time and has no queue, so this follows the
/// Spotify app every few seconds: just before a song ends it starts the next saved one. Spotify's
/// next button anywhere in Life Dashboard (the Music screen, the menu bar panel, the "Playing for
/// this block" line, Joey's "skip") goes to the next song of the mix while one is playing.
/// If something else starts playing (another playlist, Arrival music, Music while focusing, or
/// you pick a song in Spotify itself), the mix stops quietly and leaves that music alone.
///
/// Mac-only settings in UserDefaults: focusMusic.mix (the Play all buttons and Joey's words, on),
/// focusMusic.mixShuffle (off) and focusMusic.mixLoop (start again after the last song, on).
/// It only drives the Spotify app on this Mac, so nothing new goes online; Tap In untouched.
@MainActor
final class FocusMusicMix: ObservableObject {
    static let shared = FocusMusicMix()

    typealias Song = FocusMusicSaved.Song

    private enum K {
        static let on = "focusMusic.mix"
        static let shuffle = "focusMusic.mixShuffle"
        static let loop = "focusMusic.mixLoop"
    }

    /// Show the Play all buttons and let Joey start a mix.
    @Published var isOn: Bool {
        didSet {
            defaults.set(isOn, forKey: K.on)
            if !isOn && isPlaying { end("Switched off, so the mix stopped. The song carries on.") }
        }
    }
    @Published var shuffle: Bool { didSet { defaults.set(shuffle, forKey: K.shuffle) } }
    /// Start again from the first song after the last one.
    @Published var loops: Bool { didSet { defaults.set(loops, forKey: K.loop) } }

    /// True while a mix is playing (or paused) and being followed.
    @Published private(set) var isPlaying = false
    /// The area whose songs are playing (nil for blocks with no area).
    @Published private(set) var area: LifeArea?
    @Published private(set) var queue: [Song] = []
    @Published private(set) var index = 0
    @Published private(set) var isPaused = false
    @Published private(set) var isBusy = false
    /// What happened last, in a few words, for the panel's footer.
    @Published private(set) var last: String?
    /// When `last` was written, so the panel's footer shows whichever note is newer.
    @Published private(set) var lastAt = Date.distantPast

    /// The song of the mix that should be playing now.
    var current: Song? { isPlaying && queue.indices.contains(index) ? queue[index] : nil }
    func isPlaying(_ area: LifeArea?) -> Bool { isPlaying && self.area == area }
    var areaName: String { area?.title ?? "No area" }

    private let defaults = UserDefaults.standard
    private let separator = "\u{1F}"
    private var watcher: Task<Void, Never>?
    /// When the mix last asked Spotify for a song, so a slow Spotify isn't mistaken for a change.
    private var startedSongAt = Date.distantPast
    /// Seconds left on the mix's song when last seen (how a song that ended is told from one you changed).
    private var lastLeft = Int.max

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [K.on: true, K.shuffle: false, K.loop: true])
        isOn = d.bool(forKey: K.on)
        shuffle = d.bool(forKey: K.shuffle)
        loops = d.bool(forKey: K.loop)
    }

    // MARK: Playing

    /// Plays an area's saved songs one after another. False if there are none or Spotify didn't play.
    @discardableResult
    func play(area: LifeArea?) async -> Bool {
        guard !isBusy else { return false }
        let songs = FocusMusicSaved.shared.list(for: area)
        guard !songs.isEmpty else {
            note("No songs saved for \(FocusMusicSaved.areaName(area)) yet.")
            return false
        }
        isBusy = true
        defer { isBusy = false }
        watcher?.cancel()
        self.area = area
        queue = shuffle ? songs.shuffled() : songs
        index = 0
        isPlaying = true
        hookSpotify()
        guard await playCurrent() else {
            end(SpotifyService.shared.problem ?? "Spotify didn't start the mix.")
            return false
        }
        let count = songs.count == 1 ? "your 1 song" : "your \(songs.count) songs"
        note("Playing \(count) for \(FocusMusicSaved.areaName(area))\(shuffle ? ", shuffled" : "").")
        watch()
        return true
    }

    /// The next song of the mix (also what Spotify's next button does while a mix plays).
    func skip() async {
        guard isPlaying, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await advance()
    }

    func togglePause() async {
        guard isPlaying, !isBusy else { return }
        let spotify = SpotifyService.shared
        if isPaused {
            if await spotify.play() { isPaused = false }
        } else {
            if await spotify.pause() { isPaused = true }
        }
    }

    /// Stops the mix and pauses Spotify.
    func stop() async {
        guard isPlaying else { return }
        let name = FocusMusicSaved.areaName(area)
        end("Stopped the mix of \(name) songs.")
        if MacActions.isRunning("Spotify") { await SpotifyService.shared.pause() }
    }

    /// Ends the mix without touching Spotify (Music while focusing, when the block it played for
    /// is over and the music is already paused).
    func release(_ text: String) {
        guard isPlaying else { return }
        end(text)
    }

    private func playCurrent() async -> Bool {
        guard let song = current else { return false }
        startedSongAt = Date()
        lastLeft = Int.max
        isPaused = false
        let spotify = SpotifyService.shared
        if await spotify.play(uri: song.trackID) { return true }
        // Spotify that has only just opened sometimes needs another moment.
        try? await Task.sleep(for: .seconds(2))
        guard isPlaying else { return false }
        startedSongAt = Date()
        return await spotify.play(uri: song.trackID)
    }

    private func advance() async {
        guard isPlaying else { return }
        var next = index + 1
        if next >= queue.count {
            guard loops else {
                end("That was all \(queue.count) \(FocusMusicSaved.areaName(area)) songs.")
                return
            }
            if shuffle && queue.count > 2 {
                // A fresh order, but never the song that just played straight again.
                let lastID = current?.id
                var fresh = queue.shuffled()
                if fresh.first?.id == lastID { fresh.swapAt(0, fresh.count - 1) }
                queue = fresh
            }
            next = 0
        }
        index = next
        if !(await playCurrent()) {
            end(SpotifyService.shared.problem ?? "Spotify didn't play the next song, so the mix stopped.")
        }
    }

    /// Ends the mix without touching what Spotify is doing.
    private func end(_ text: String) {
        watcher?.cancel()
        watcher = nil
        isPlaying = false
        isPaused = false
        queue = []
        index = 0
        unhookSpotify()
        note(text)
    }

    // MARK: Following Spotify

    private func hookSpotify() {
        // Spotify's next button anywhere in the app goes to the mix's next song.
        SpotifyService.nextOverride = {
            let mix = FocusMusicMix.shared
            guard mix.isPlaying else { return false }
            await mix.skip()
            return true
        }
        // Anything else asked to play (another playlist, Arrival music, focus music) ends the mix.
        SpotifyService.willPlay = { uri in
            let mix = FocusMusicMix.shared
            guard mix.isPlaying, uri != mix.current?.trackID else { return }
            mix.end("Something else started playing, so the mix stopped.")
        }
    }

    private func unhookSpotify() {
        SpotifyService.nextOverride = nil
        SpotifyService.willPlay = nil
    }

    private func watch() {
        watcher?.cancel()
        watcher = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isPlaying else { return }
                let wait = await self.check()
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// Looks at Spotify once and moves on when the song is ending. Returns the seconds to the next look.
    private func check() async -> Double {
        guard isPlaying, !isBusy, let song = current else { return 3 }
        guard MacActions.isRunning("Spotify") else {
            end("Spotify was closed, so the mix stopped.")
            return 3
        }
        let sep = Shell.quoted(separator)
        let script = """
        tell application "Spotify"
            set s to player state as string
            if s is "stopped" then return s
            set t to current track
            return s & \(sep) & (id of t) & \(sep) & ((((duration of t) / 1000) - player position) as integer)
        end tell
        """
        let result = await Shell.appleScript(script, timeout: 8)
        // Something may have changed while Spotify answered.
        guard isPlaying, !isBusy, current?.id == song.id else { return 2 }
        guard result.ok else { return 4 }
        let parts = result.text.components(separatedBy: separator)
        let state = parts[0]
        let settling = Date().timeIntervalSince(startedSongAt) < 6
        let endedNaturally = lastLeft <= 15

        if state == "stopped" {
            if settling { return 2 }
            if endedNaturally { await moveOn() } else { end("Spotify stopped, so the mix stopped.") }
            return 2
        }
        guard parts.count >= 3 else { return 4 }
        if parts[1] == song.trackID {
            let left = Int(parts[2]) ?? Int.max
            lastLeft = left
            let paused = state != "playing"
            if isPaused != paused { isPaused = paused }
            if paused { return 4 }
            // Start the next one just as this ends, before Spotify picks something of its own.
            if left <= 1 {
                await moveOn()
                return 2
            }
            return left <= 8 ? 1 : 3
        }
        // Another song is on. Right after asking for ours, Spotify may still be catching up.
        if settling { return 1 }
        if endedNaturally {
            // Ours ended and Spotify carried on with something of its own.
            await moveOn()
        } else {
            end("You put something else on, so the mix stopped.")
        }
        return 2
    }

    private func moveOn() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await advance()
    }

    @discardableResult
    private func note(_ text: String) -> String {
        last = text
        lastAt = Date()
        return text
    }

    // MARK: Joey

    /// Joey's focus_music actions mix ("play my Mind songs") and stop_mix, and status, pause,
    /// resume and skip while a mix plays with no block music of its own. Nil otherwise.
    func joey(action: String, area areaText: String) async -> String? {
        let blockMusic = FocusMusic.shared.startedByUs
        switch action {
        case "mix":
            guard isOn else {
                return "Playing saved songs as a mix is switched off (Focus screen, \u{201C}Songs that kept you going\u{201D}, the sliders menu at its top right). Say so in one short sentence."
            }
            let given = Self.area(from: areaText)
            guard let pick = pickArea(given: given, named: !areaText.isEmpty) else {
                let which = areaText.isEmpty ? "" : " for \(FocusMusicSaved.areaName(given))"
                return "No songs saved\(which) yet, so there's no mix to play. The heart on the \u{201C}Playing for this block\u{201D} line saves songs while a focus block plays its own music. Say so briefly."
            }
            guard await play(area: pick) else {
                return "The mix didn't start: \(last ?? "Spotify didn't play"). Say so in one short sentence."
            }
            return "Started a mix of the \(queue.count) songs saved for \(FocusMusicSaved.areaName(pick))\(shuffle ? ", shuffled" : "") (first: \(songLine())). They play one after another\(loops ? " and start again after the last" : ""). Confirm in one short sentence; \u{201C}skip\u{201D} goes to the next one and \u{201C}stop the mix\u{201D} ends it."
        case "stop_mix":
            guard isPlaying else { return "No mix of saved songs is playing. Say so in one short sentence." }
            await stop()
            return "Stopped the mix and paused Spotify. Confirm in one short sentence."
        case "skip" where isPlaying && !blockMusic:
            await skip()
            return "Skipped to the next song of the \(areaName) mix: \(songLine()). Say the new song in one short sentence."
        case "pause" where isPlaying && !blockMusic:
            if !isPaused { await togglePause() }
            return "Paused the \(areaName) mix. Confirm in one short sentence; \u{201C}carry on\u{201D} brings it back."
        case "resume" where isPlaying && !blockMusic:
            if isPaused { await togglePause() }
            return "The \(areaName) mix is playing again: \(songLine()). Confirm in one short sentence."
        case "status", "":
            guard isPlaying && !blockMusic else { return nil }
            return "No focus block has its own music, but the user's mix of saved \(areaName) songs is playing: \(songLine()), song \(index + 1) of \(queue.count)\(isPaused ? " (paused)" : ""). Answer briefly."
        default:
            return nil
        }
    }

    /// The area to play: the one named, else the block's area, else the area with the most songs.
    private func pickArea(given: LifeArea?, named: Bool) -> LifeArea?? {
        let saved = FocusMusicSaved.shared
        if named {
            if saved.list(for: given).isEmpty { return nil }
            return .some(given)
        }
        let here = saved.currentArea
        if !saved.list(for: here).isEmpty { return .some(here) }
        let areas = saved.areasWithSongs
        guard var best = areas.first else { return nil }
        for area in areas where saved.list(for: area).count > saved.list(for: best).count { best = area }
        return .some(best)
    }

    private func songLine() -> String {
        guard let song = current else { return "nothing" }
        return "\u{201C}\(song.name)\u{201D}" + (song.artist.isEmpty ? "" : " by \(song.artist)")
    }

    /// Joey's instant words (Services/JoeyFast.swift), with no AI call: "play my Mind songs",
    /// "play my work mix", "play my saved songs", "play my focus mix", "stop the mix".
    /// Nil for anything else, or an area with no songs (so Joey can look in Spotify instead).
    func instant(_ raw: String) async -> String? {
        guard isOn else { return nil }
        let text = raw.lowercased()
            .components(separatedBy: CharacterSet.letters.union(.whitespaces).inverted).joined()
            .split(separator: " ").joined(separator: " ")
        if ["stop the mix", "stop my mix", "stop the focus mix", "stop my focus mix"].contains(text) {
            guard isPlaying else { return nil }
            await stop()
            return "Stopped the mix."
        }
        var rest = text
        if rest.hasPrefix("hey joey ") { rest.removeFirst(9) }
        if rest.hasPrefix("please ") { rest.removeFirst(7) }
        guard let start = ["play my ", "put on my ", "start my "].first(where: { rest.hasPrefix($0) }) else { return nil }
        rest.removeFirst(start.count)
        let words = rest.split(separator: " ").map(String.init)
        guard let tail = words.last, ["songs", "mix"].contains(tail) else { return nil }
        let middle = words.dropLast().filter { !["focus", "saved", "blocks", "block", "please"].contains($0) }
        let area: LifeArea??
        switch middle.count {
        case 0:
            // "play my saved songs" / "play my focus mix", but not plain "play my songs".
            guard words.count >= 2 else { return nil }
            area = pickArea(given: nil, named: false)
        case 1:
            guard let found = LifeArea.allCases.first(where: { $0.rawValue == middle[0] }) else { return nil }
            area = pickArea(given: found, named: true)
        default:
            return nil
        }
        guard let pick = area else { return nil }
        guard await play(area: pick) else { return last }
        return "Playing your \(FocusMusicSaved.areaName(pick)) songs" + (current.map { ", starting with \($0.name)." } ?? ".")
    }

    /// "mind", "Mind", "Mind blocks" → .mind. Empty or unknown → nil.
    static func area(from text: String) -> LifeArea? {
        let word = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return nil }
        return LifeArea.allCases.first { word == $0.rawValue || word.hasPrefix($0.rawValue) || word.contains($0.title.lowercased()) }
    }
}

// MARK: - Play all button

/// "Play all" on an area's group in "Songs that kept you going"; "Stop" while that area's mix plays.
struct FocusMusicMixButton: View {
    let area: LifeArea?
    @ObservedObject private var mix = FocusMusicMix.shared

    var body: some View {
        if mix.isOn {
            if mix.isPlaying(area) {
                Button {
                    Task { await mix.stop() }
                } label: {
                    Label("Stop", systemImage: "stop.circle")
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .help("Stop the mix and pause Spotify")
            } else {
                Button {
                    Task { await mix.play(area: area) }
                } label: {
                    Label("Play all", systemImage: "play.circle")
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(mix.isBusy)
                .help("Play the \(FocusMusicSaved.areaName(area)) songs one after another in Spotify, as a small focus mix")
            }
        }
    }
}

// MARK: - Now playing

/// The mix that's playing, at the top of "Songs that kept you going": area, which song of how
/// many, and pause, skip and stop.
struct FocusMusicMixBar: View {
    @ObservedObject private var mix = FocusMusicMix.shared

    var body: some View {
        if mix.isPlaying, let song = mix.current {
            let tint = mix.area?.color ?? Color.secondary
            HStack(spacing: 10) {
                Image(systemName: mix.isPaused ? "pause.circle.fill" : "music.note.list")
                    .font(.title3)
                    .foregroundStyle(tint)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(detail(song))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .monospacedDigit()
                }
                Spacer(minLength: 6)
                Group {
                    Button {
                        Task { await mix.togglePause() }
                    } label: {
                        Image(systemName: mix.isPaused ? "play.fill" : "pause.fill")
                            .frame(width: 26, height: 20)
                    }
                    .help(mix.isPaused ? "Carry on with the mix" : "Pause the mix")
                    .accessibilityLabel(mix.isPaused ? "Carry on" : "Pause")
                    Button {
                        Task { await mix.skip() }
                    } label: {
                        Image(systemName: "forward.fill")
                            .frame(width: 26, height: 20)
                    }
                    .help("Next song of the mix")
                    .accessibilityLabel("Next song")
                    Button {
                        Task { await mix.stop() }
                    } label: {
                        Image(systemName: "stop.fill")
                            .frame(width: 26, height: 20)
                    }
                    .help("Stop the mix and pause Spotify")
                    .accessibilityLabel("Stop the mix")
                }
                .buttonStyle(.bordered)
                .disabled(mix.isBusy)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.12)))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(mix.areaName) mix, song \(mix.index + 1) of \(mix.queue.count): \(song.name)")
        }
    }

    private func detail(_ song: FocusMusicSaved.Song) -> String {
        var parts = ["\(mix.areaName) mix", "\(mix.index + 1) of \(mix.queue.count)"]
        if !song.artist.isEmpty { parts.append(song.artist) }
        if mix.shuffle { parts.append("shuffled") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Settings

/// The sliders menu at the top right of "Songs that kept you going".
struct FocusMusicMixSettings: View {
    @ObservedObject private var mix = FocusMusicMix.shared

    var body: some View {
        Menu {
            Toggle("Play all buttons and Joey\u{2019}s \u{201C}play my Mind songs\u{201D}", isOn: $mix.isOn)
            Divider()
            Toggle("Shuffle the mix", isOn: $mix.shuffle)
                .disabled(!mix.isOn)
            Toggle("Start again after the last song", isOn: $mix.loops)
                .disabled(!mix.isOn)
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Playing an area's songs as a mix")
    }
}

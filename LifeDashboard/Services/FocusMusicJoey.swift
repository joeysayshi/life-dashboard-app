import SwiftUI

// MARK: - Ask Joey about the focus block's music

/// Ask Joey about the block's music (27 Nov): while a focus block plays its own music (Music while
/// focusing, Services/FocusMusic.swift), you can ask Joey "what's playing for this block?", "skip
/// this song", "pause the focus music" or "carry on with the music", typed or out loud, anywhere you
/// talk to Joey. He answers with the song (and the playlist and area it's for) and uses the same
/// pause and skip as the menu bar panel, the welcome screen and the card under the timer, so the
/// block keeps running: pausing only pauses the music, and resuming the block after a pause won't
/// start it again behind your back.
///
/// It's Joey's focus_music tool (Services/AssistantTools.swift). While a block has its own music,
/// his ordinary Spotify pause / play / next (the spotify tool, and the instant "pause", "skip"
/// words in Services/JoeyFast.swift) go through here too, so they keep the block's music in step.
/// When no block is playing its own music, everything works exactly as before. Joey also gets one
/// line about the block's music in his picture of the day, so he can answer without asking Spotify.
///
/// Switch: Focus screen, "Music while focusing" panel: "Joey can answer and control the block's
/// music" (UserDefaults focusMusic.joey, on). Only uses the Spotify app on this Mac through
/// AppleScript; nothing new goes online or is saved. Tap In untouched.
@MainActor
enum FocusMusicJoey {
    static let key = "focusMusic.joey"

    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// True while the music playing is the running block's own music.
    static var blockHasMusic: Bool {
        let music = FocusMusic.shared
        let timer = FocusTimer.shared
        return music.isOn && music.startedByUs && timer.isActive && timer.phase == .focus
    }

    /// Paused by hand, with the block, or Spotify itself says it's paused.
    private static var isPaused: Bool {
        let music = FocusMusic.shared
        if music.heldByHand || music.pausedByUs { return true }
        if let now = SpotifyService.shared.now { return !now.isPlaying }
        return false
    }

    // MARK: Joey's focus_music tool

    static func report(action: String) async -> String {
        guard isOn else {
            return "Joey answering about the focus block's music is switched off (Focus screen, \u{201C}Music while focusing\u{201D} panel). Use the spotify tool for ordinary music control instead."
        }
        guard blockHasMusic else { return whyNoMusic() }
        let music = FocusMusic.shared
        switch action {
        case "pause":
            if music.heldByHand || music.pausedByUs {
                return "The block's music is already paused. \(blockLine()) Say so in one short sentence."
            }
            await music.holdByHand(saying: "Music paused by Joey; the block carries on.")
            guard music.heldByHand else {
                return "Spotify didn't pause. Suggest the pause button under the timer or in the menu bar panel."
            }
            return "Paused the block's music. The focus block keeps running (\(blockLine())). Confirm in one short sentence; \u{201C}carry on with the music\u{201D} brings it back."
        case "resume":
            await carryOn()
            await SpotifyService.shared.refresh()
            return "The block's music is playing again: \(nowLine()). \(blockLine()) Confirm in one short sentence."
        case "skip":
            await music.skipByHand()
            // A moment for Spotify to move to the next song before asking what it is.
            try? await Task.sleep(for: .milliseconds(700))
            await SpotifyService.shared.refresh()
            return "Skipped to the next song of the block's music: \(nowLine()). The block keeps running. Say the new song in one short sentence."
        default:
            await SpotifyService.shared.refresh()
            var lines = ["Playing for this focus block: \(nowLine())."]
            lines.append(blockLine())
            if music.heldByHand { lines.append("The user paused the music by hand; the block carries on.") }
            else if music.pausedByUs { lines.append("The music is paused because the block is paused.") }
            lines.append("You can pause, carry on or skip it with focus_music, and the block keeps running. Answer in one or two short sentences.")
            return lines.joined(separator: " ")
        }
    }

    // MARK: Ordinary Spotify words while a block has its own music

    /// Pause / play / next while the block plays its own music go through FocusMusic, so the block's
    /// music stays in step. Nil when there's no block music (then Spotify is controlled as before).
    static func routeSpotify(_ action: String) async -> String? {
        guard isOn, blockHasMusic else { return nil }
        let music = FocusMusic.shared
        switch action {
        case "pause":
            if !(music.heldByHand || music.pausedByUs) {
                await music.holdByHand(saying: "Music paused by Joey; the block carries on.")
            }
            return "Paused the block's music. The focus block keeps going."
        case "play":
            await carryOn()
            return "Carrying on with the block's music."
        case "next":
            await music.skipByHand()
            return "Skipped. Still playing for this block."
        default:
            return nil
        }
    }

    /// One line for Joey's picture of the day (DashboardContext), only while a block has its own music.
    static func contextLine() -> String? {
        guard isOn, blockHasMusic else { return nil }
        return "Music for this focus block: \(nowLine())" + (isPaused ? " (paused)." : ".")
            + " For \u{201C}what's playing\u{201D}, \u{201C}skip this song\u{201D} or \u{201C}pause the focus music\u{201D}, use focus_music."
    }

    // MARK: Pieces

    private static func carryOn() async {
        let music = FocusMusic.shared
        if music.heldByHand || music.pausedByUs {
            await music.carryOnByHand(saying: "Music carried on by Joey.")
        } else if MacActions.isRunning("Spotify") {
            // Paused in Spotify itself: just play.
            await SpotifyService.shared.play()
        }
    }

    /// The song when Spotify's connected on the Music screen, plus what started for the block.
    private static func nowLine() -> String {
        let music = FocusMusic.shared
        var parts: [String] = []
        if let now = SpotifyService.shared.now, !now.name.isEmpty {
            parts.append(now.artist.isEmpty ? "\u{201C}\(now.name)\u{201D}" : "\u{201C}\(now.name)\u{201D} by \(now.artist)")
            if !music.playingName.isEmpty { parts.append("from \(music.playingName)") }
        } else {
            parts.append(music.playingName.isEmpty ? "whatever Spotify last played" : music.playingName)
            parts.append("(the song's name isn't known: Spotify isn't connected on the Music screen)")
        }
        if let area = music.playingArea { parts.append("chosen for \(area.title)") }
        return parts.joined(separator: " ")
    }

    private static func blockLine() -> String {
        let timer = FocusTimer.shared
        let name = timer.label.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = name.isEmpty ? "The block has no name" : "The block is \u{201C}\(name)\u{201D}"
        if let area = timer.area { text += " (\(area.title))" }
        text += timer.status == .paused ? ", paused with \(timer.timeText) left." : ", \(timer.timeText) left."
        return text
    }

    private static func whyNoMusic() -> String {
        let music = FocusMusic.shared
        let timer = FocusTimer.shared
        if !music.isOn {
            return "Music while focusing is switched off, so focus blocks don't have their own music. It can be switched on on the Focus screen, \u{201C}Music while focusing\u{201D}. For whatever Spotify is playing, use the spotify tool."
        }
        if !timer.isActive || timer.phase != .focus {
            return "No focus block is running right now, so there's no block music. \(music.headline). For whatever Spotify is playing, use the spotify tool."
        }
        var text = "A focus block is running, but its music didn't come from Music while focusing (Spotify may already have been playing when it started, or it couldn't start)."
        if let last = music.last { text += " Last note: \(last)" }
        return text + " For whatever Spotify is playing, use the spotify tool."
    }
}

/// The switch, inside the Focus screen's "Music while focusing" panel.
struct FocusMusicJoeySettings: View {
    @AppStorage(FocusMusicJoey.key) private var isOn = true

    var body: some View {
        Toggle("Joey can answer and control the block's music", isOn: $isOn)
            .help("Ask Joey \u{201C}what's playing for this block?\u{201D}, \u{201C}skip this song\u{201D} or \u{201C}pause the focus music\u{201D}. Pausing only pauses the music; the block keeps running.")
    }
}

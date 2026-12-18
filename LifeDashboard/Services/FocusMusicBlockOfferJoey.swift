import SwiftUI

// MARK: - Ask Joey "use my saved songs for this block"

/// Ask Joey "use my saved songs for this block" (27 Nov): while a focus block runs on an area that has
/// saved songs ("Songs that kept you going", Services/FocusMusicSaved.swift) but no music of its own
/// in "Different music for each area", Joey takes the same offer as the "Use your saved Mind songs?"
/// line under the timer (Views/Today/FocusTimerAreaMusicHint.swift), in the menu bar panel and on the
/// welcome screen: that area is set to play its saved songs and, if the block's own music is playing
/// right now, it switches to them straight away; otherwise they start with the next block on that
/// area. "Undo that" puts it back (through set_area_music's undo, Services/FocusMusicAreasJoey.swift).
///
/// Typed or out loud. The plain wording ("use my saved songs for this block", "play my saved Mind
/// songs for this block", "switch this block to my saved songs") is done straight away with no AI
/// call (JoeyFast); anything else, like "yes, use them" after the offer, goes to Claude, who calls
/// set_area_music with action this_block. While the offer is showing, Joey's context says so, so he
/// knows what "use them" means; he doesn't bring it up himself.
///
/// It never starts a block and never switches Music while focusing on. If "Different music for each
/// area" was off it's switched on, because asking for this means wanting it used (as set_area_music
/// does). Switch: the same one as set_area_music, "Joey can set each area's music" (Focus screen,
/// "Music while focusing" panel; UserDefaults focusMusic.joeySetsAreas). Nothing new is stored or
/// sent anywhere; Tap In untouched.
@MainActor
enum FocusMusicBlockOfferJoey {

    /// What happened when the offer was taken.
    private struct Taken {
        let area: LifeArea
        let count: Int
        let before: FocusMusicAreas.Choice?
        let switchedNow: Bool
        let turnedOnAreas: Bool
    }

    /// The running focus block's area, when it's a focus block that's running or paused.
    private static var blockArea: LifeArea? {
        let timer = FocusTimer.shared
        guard timer.isActive, timer.phase == .focus else { return nil }
        return timer.area
    }

    /// True while a focus block (not a break) is running or paused.
    private static var blockRuns: Bool {
        let timer = FocusTimer.shared
        return timer.isActive && timer.phase == .focus
    }

    /// Sets the area to its saved songs and switches the block's music now, exactly like "Use them".
    private static func take(_ area: LifeArea) -> Taken {
        let music = FocusMusic.shared
        let areas = FocusMusicAreas.shared
        let before = areas.choices[area]
        // Switches now only when this block's own music is playing (not paused, not something you put on).
        let switchedNow = music.startedByUs && !music.pausedByUs && !music.heldByHand
        let turnedOn = !areas.isOn
        if turnedOn { areas.isOn = true }
        areas.useSavedSongs(for: area)
        FocusMusicAreasJoey.remember(area, before: before)
        // The offer lines (timer, menu bar, welcome) stay closed for this block, even after an undo.
        FocusTimerAreaMusicHintMemory.shared.closed = area
        music.useBlockAreaMusicNow()
        return Taken(area: area, count: FocusMusicSaved.shared.list(for: area).count,
                     before: before, switchedNow: switchedNow, turnedOnAreas: turnedOn)
    }

    private static func songs(_ count: Int) -> String { count == 1 ? "1 saved song" : "\(count) saved songs" }

    // MARK: Instant words (JoeyFast)

    /// "Use my saved songs for this block" and the like, done with no AI call. Nil for anything it
    /// isn't sure about, or when it can't simply be done, so Claude answers with the reason.
    static func instant(_ raw: String) -> String? {
        guard FocusMusicAreasJoey.isOn, FocusMusic.shared.isOn else { return nil }
        var text = raw.lowercased()
            .components(separatedBy: CharacterSet.letters.union(.whitespaces).inverted).joined()
            .split(separator: " ").joined(separator: " ")
        for lead in ["hey joey ", "joey ", "yes ", "yeah ", "ok ", "okay ", "sure ", "please ", "can you ", "could you "] where text.hasPrefix(lead) {
            text.removeFirst(lead.count)
        }
        if text.hasSuffix(" please") { text.removeLast(7) }
        guard ["use ", "play ", "put on ", "switch to ", "switch this block to ", "give me "].contains(where: { text.hasPrefix($0) }),
              ["this block", "this focus block", "this session"].contains(where: { text.hasSuffix($0) }),
              text.contains("song"),
              ["saved", "my songs", "kept me going", "hearted"].contains(where: { text.contains($0) }) else { return nil }
        guard let area = blockArea else { return nil }
        // "…my Work songs…" during a Mind block isn't this offer: Claude sorts that out.
        let words = Set(text.split(separator: " ").map(String.init))
        if LifeArea.allCases.contains(where: { $0 != area && words.contains($0.rawValue) }) { return nil }
        let areas = FocusMusicAreas.shared
        guard FocusMusicSaved.shared.list(for: area).count > 0, !areas.playsSavedSongs(area) || !areas.isOn else { return nil }

        let done = take(area)
        var reply = "\(area.title) blocks now play your \(songs(done.count))."
        reply += done.switchedNow ? " Switching to them now." : " They'll start with the next \(area.title) block; say \u{201C}play my \(area.title) songs\u{201D} to hear them now."
        if let before = done.before { reply += " (Before: \(before.name).)" }
        if done.turnedOnAreas { reply += " I switched on \u{201C}Different music for each area\u{201D} for it." }
        return reply + " Say \u{201C}undo that\u{201D} to put it back."
    }

    // MARK: Joey's set_area_music tool, action this_block

    static func run(area areaName: String) -> String {
        guard FocusMusicAreasJoey.isOn else {
            return "Joey setting each area's music is switched off (Focus screen, \u{201C}Music while focusing\u{201D} panel). The user can tap \u{201C}Use them\u{201D} on the line under the timer instead."
        }
        guard blockRuns else {
            return "No focus block is running, so there's no block to switch. To make an area's future blocks play its saved songs, use set_area_music with action set and music \u{201C}saved songs\u{201D}; to hear them now, focus_music with action mix. Ask which they want."
        }
        guard let area = blockArea else {
            return "The running block has no life area, and saved songs are kept per area. Ask which area's saved songs they mean: to hear them now use focus_music with action mix and that area."
        }
        if let named = FocusMusicMix.area(from: areaName), named != area {
            return "The running block is on \(area.title), not \(named.title). To hear the \(named.title) songs now, use focus_music with action mix and area \(named.rawValue); to make \(area.title) blocks play \(area.title)'s saved songs, call this again without an area. Ask which they meant."
        }
        let music = FocusMusic.shared
        guard music.isOn else {
            return "Music while focusing is switched off, so blocks don't play music: it's the switch at the top right of the Focus screen's \u{201C}Music while focusing\u{201D} panel. Nothing was changed. Say so; to hear the songs anyway, focus_music with action mix plays them."
        }
        let count = FocusMusicSaved.shared.list(for: area).count
        guard count > 0 else {
            return "No \(area.title) songs are saved yet, so nothing was changed. They can heart a song on the \u{201C}Playing for this block\u{201D} line or tell you \u{201C}remember this song\u{201D}. Say so in one sentence."
        }
        let areas = FocusMusicAreas.shared
        if areas.isOn, areas.playsSavedSongs(area) {
            let playing = music.startedByUs && music.playingArea == area && FocusMusicMix.shared.isPlaying
            return "\(area.title) blocks already play the user's \(songs(count))" + (playing ? ", and they're playing now." : ". The block's own music isn't playing them right now (paused, or Spotify was already playing when it started); focus_music with action mix and area \(area.rawValue) plays them now if they want.") + " Say so briefly."
        }

        let done = take(area)
        var lines = ["\(area.title) focus blocks now play the user's \(songs(done.count)), one after another (the same as \u{201C}Use them\u{201D} on the offer under the timer)."]
        lines.append(done.switchedNow
            ? "The block's music is switching to them now."
            : "The block's own music isn't playing right now (paused, or Spotify was already playing when it started), so they start with the next \(area.title) block; focus_music with action mix plays them now if asked.")
        if let before = done.before { lines.append("Before, \(area.title) played \(before.name).") }
        if done.turnedOnAreas { lines.append("\u{201C}Different music for each area\u{201D} was off, so it's switched on now.") }
        lines.append("\u{201C}Undo that\u{201D} (set_area_music, action undo) puts it back. Confirm in one short sentence.")
        return lines.joined(separator: " ")
    }

    // MARK: Joey's context

    /// One line while the offer is showing, so Joey knows what "use them" means. Nil otherwise.
    static func contextLine() -> String? {
        let music = FocusMusic.shared
        let areas = FocusMusicAreas.shared
        let skipped = FocusTimerAreaMusicHint.skipped(in: UserDefaults.standard.string(forKey: FocusTimerAreaMusicHint.skippedKey) ?? "")
        guard FocusMusicAreasJoey.isOn, music.isOn, areas.isOn, FocusTimer.shared.status == .running,
              let area = blockArea, areas.choices[area] == nil, !skipped.contains(area.rawValue) else { return nil }
        let count = FocusMusicSaved.shared.list(for: area).count
        guard count >= FocusTimerAreaMusicHint.fewestSongs else { return nil }
        return "The running \(area.title) block has no music of its own, but \(songs(count)) for \(area.title) (the app is offering \u{201C}Use your saved \(area.title) songs?\u{201D}). If the user says \u{201C}use them\u{201D} or \u{201C}use my saved songs for this block\u{201D}, call set_area_music with action this_block. Don't bring it up unless they ask about music."
    }
}

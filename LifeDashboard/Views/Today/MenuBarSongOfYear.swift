import SwiftUI
import AppKit

// MARK: - "Song of the year" in the menu bar panel

/// Song of the year in the menu bar panel (28 Nov): around New Year, a small line under the idle
/// timer in the menu bar panel with the year's most replayed focus song, a play button and a heart,
/// so it's one click away without tapping in or opening the main window.
/// It's the same song as the welcome screen's "Your song of 2026" card (TapIn/WelcomeSongOfYear.swift)
/// and the "On repeat" tile on the Review screen's "Your year" card (Views/YearlyOnRepeat.swift): the
/// one that played most (twice or more) in the focus blocks that started that year, from
/// "Remember what played in each block" (Services/FocusMusicPlayed.swift). The heart saves it to
/// "Songs that kept you going" for the area it played in most, or takes it off.
///
/// When it shows: the same window as the welcome card (20 Dec to 31 Dec for this year, "so far"
/// until the 31st; 1 Jan to 14 Jan for the year just ended; or all year with the welcome card's
/// "Show it any time of year"), only while the timer is idle and no "Songs you went back to" row is
/// showing (so the panel stays short). × shares the welcome card's answer (welcome.songOfYearClosed):
/// closing it in either place hides both for that year. The open button goes to "Your year" on the
/// Review screen. Follows "Remember what played in each block" and the "Your year" card's On repeat
/// switch, so it never switches anything on by itself.
/// Switch: Settings, General, "Focus timer": "Show the song of the year in the menu bar panel around
/// New Year" (UserDefaults menuBar.songOfYear, on). Only reads what's already written down; nothing
/// new is stored or goes online; Tap In untouched.
/// Copy (28 Nov): a small copy button before the open button puts "My song of 2026: … (23 plays)"
/// on the clipboard (the same text as the Today panel's Copy, TodaySongOfYear.shareText) and shows
/// a tick for two seconds; the row's right-click menu has "Copy" and "Copy with Spotify link".
/// Switch menuBar.songOfYearCopy (on), indented under the row's switch in Settings.
@MainActor
enum MenuBarSongOfYear {
    static let key = "menuBar.songOfYear"
    /// The copy button on the row (28 Nov). On by default.
    static let copyKey = "menuBar.songOfYearCopy"

    /// The year's song for the menu bar, or nil when there's nothing to show.
    /// Same counting and window as WelcomeSongOfYear.pick(), but with the menu bar's own switch
    /// (the welcome card's switch doesn't hide this one); the × answer is shared.
    static func pick(now: Date = Date()) -> WelcomeSongOfYear.Pick? {
        let d = UserDefaults.standard
        guard d.object(forKey: key) as? Bool ?? true, YearlyOnRepeat.isOn,
              !FocusTimer.shared.isActive, !MenuBarBlockSongs.shows(),
              let y = WelcomeSongOfYear.year(now: now),
              d.string(forKey: WelcomeSongOfYear.closedKey) != String(y) else { return nil }
        let cal = Calendar.current
        guard let start = cal.date(from: DateComponents(year: y, month: 1, day: 1)) else { return nil }
        let end = YearlyOnRepeat.end(of: start)
        let blocks = YearlyOnRepeat.blocks(from: start, to: end)
        guard !blocks.isEmpty else { return nil }
        // Counted the same way as the "Your year" card's tile and the welcome card.
        let entries = FocusMusicWeekly.entries(blocks, now: start)
            .filter { $0.plays >= FocusMusicWeekly.fewestPlays }
        guard let top = entries.first else { return nil }
        var lastYearToo = false
        if let before = cal.date(byAdding: .year, value: -1, to: start),
           let previous = YearlyOnRepeat.top(from: before, to: start) {
            lastYearToo = previous.trackID == top.trackID
        }
        let today = cal.dateComponents([.month, .day], from: now)
        let soFar = now < end && !(today.month == 12 && today.day == 31)
        return WelcomeSongOfYear.Pick(year: y, start: start, end: end, top: top,
                                      runnerUp: entries.dropFirst().first, soFar: soFar,
                                      topLastYearToo: lastYearToo)
    }
}

/// The row itself, under the idle timer. Shows nothing when there's nothing to show.
@MainActor
struct MenuBarSongOfYearRow: View {
    @ObservedObject private var played = FocusMusicPlayed.shared
    @ObservedObject private var saved = FocusMusicSaved.shared
    @ObservedObject private var timer = FocusTimer.shared
    @ObservedObject private var memory = WelcomeBlockSongsMemory.shared
    @AppStorage(MenuBarSongOfYear.key) private var isOn = true
    @AppStorage(WelcomeSongOfYear.anyTimeKey) private var anyTime = false
    /// Shared with the welcome screen's card: × in either place hides both for that year.
    @AppStorage(WelcomeSongOfYear.closedKey) private var closed = ""
    @AppStorage(YearlyOnRepeat.key) private var yearlyOn = true
    @AppStorage(MenuBarBlockSongs.key) private var blockSongsOn = true
    @AppStorage(WelcomeBlockSongs.closedKey) private var blockSongsClosed = ""
    @AppStorage(MenuBarSongOfYear.copyKey) private var copyOn = true
    @State private var playing = false
    /// True for two seconds after copying, so the button shows a tick.
    @State private var copied = false
    /// Opens "Your year" on the Review screen in the main window.
    let open: () -> Void

    var body: some View {
        // Reads the observed values so the row follows them.
        let _ = (played.blocks.count, played.recording, played.isOn, saved.songs.count, saved.isOn,
                 timer.isActive, memory.touched, isOn, anyTime, closed, yearlyOn,
                 blockSongsOn, blockSongsClosed)
        Group {
            if let pick = MenuBarSongOfYear.pick() {
                content(pick)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: closed)
    }

    private func content(_ pick: WelcomeSongOfYear.Pick) -> some View {
        let entry = pick.top
        let color = entry.area?.color ?? Theme.accent
        let isSaved = saved.isSaved(entry.trackID, area: entry.area)
        let areaName = FocusMusicSaved.areaName(entry.area)
        let title = pick.soFar ? "Song of \(String(pick.year)) so far" : "Song of \(String(pick.year))"
        return HStack(spacing: 10) {
            Image(systemName: "star.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(color))
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(title + " · " + FocusMusicWeekly.count(entry)
                     + (pick.topLastYearToo ? " · top last year too" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .help(helpText(pick))
            Spacer(minLength: 4)
            Button {
                play(entry)
            } label: {
                if playing {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "play.fill")
                }
            }
            .buttonStyle(.borderless)
            .disabled(playing)
            .help("Play \u{201C}\(entry.name)\u{201D} in Spotify")
            .accessibilityLabel("Play \(entry.name)")
            if saved.isOn {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { toggle(entry, pick: pick) }
                } label: {
                    Image(systemName: isSaved ? "heart.fill" : "heart")
                        .foregroundStyle(isSaved ? Color.pink : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(isSaved ? "Saved for \(areaName). Click to take it off."
                      : "Save it to \u{201C}Songs that kept you going\u{201D} for \(areaName)")
                .accessibilityLabel(isSaved ? "Saved song, remove" : "Save this song")
            }
            if copyOn {
                Button {
                    copy(pick)
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(copied ? Theme.accent : .secondary)
                .help(copied ? "Copied" : "Copy \u{201C}\(TodaySongOfYear.shareText(pick))\u{201D} to paste into a message. Right-click the row for a version with the Spotify link.")
                .accessibilityLabel(copied ? "Copied" : "Copy the song of the year as text")
            }
            Button {
                open()
            } label: {
                Image(systemName: "arrow.up.forward.app")
                    .font(.caption.weight(.semibold))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("\u{201C}Your year\u{201D} on the Review screen, with the top song of each month")
            .accessibilityLabel("Open your year")
            Button {
                closed = String(pick.year)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Hide it for \(String(pick.year)) (on the welcome screen too)")
            .accessibilityLabel("Hide the song of the year")
        }
        .frame(minHeight: 24)
        .contextMenu {
            if saved.isOn {
                Button(isSaved ? "Take it off \(areaName)" : "Save for \(areaName)") {
                    toggle(entry, pick: pick)
                }
            }
            Button("Play in Spotify") { play(entry) }
            if let second = pick.runnerUp {
                Button("Play the runner-up: \(YearlyOnRepeat.title(second))") { play(second) }
            }
            Button("Your year") { open() }
            if copyOn {
                Divider()
                Button("Copy \u{201C}My song of \(String(pick.year))\u{201D}") { copy(pick) }
                if TodaySongOfYear.spotifyLink(entry.trackID) != nil {
                    Button("Copy with Spotify link") { copy(pick, withLink: true) }
                }
            }
            Divider()
            Button("Hide for \(String(pick.year))") { closed = String(pick.year) }
        }
        .accessibilityElement(children: .contain)
    }

    private func helpText(_ pick: WelcomeSongOfYear.Pick) -> String {
        var text = "The most replayed song in your \(String(pick.year)) focus blocks: "
            + YearlyOnRepeat.title(pick.top) + ", " + FocusMusicWeekly.count(pick.top)
        if let second = pick.runnerUp {
            text += ". Runner-up: \(YearlyOnRepeat.title(second)), \(second.plays) plays"
        }
        if YearlyOnRepeat.mayBeCutShortFrom(pick.start) {
            text += ". " + YearlyOnRepeat.cutShortNote
        }
        return text
    }

    /// Copy: puts the share line on the clipboard (same text as the Today panel's Copy)
    /// and shows a tick for two seconds.
    private func copy(_ pick: WelcomeSongOfYear.Pick, withLink: Bool = false) {
        MacActions.copyToClipboard(TodaySongOfYear.shareText(pick, withLink: withLink))
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeOut(duration: 0.15)) { copied = false }
        }
    }

    private func play(_ entry: FocusMusicWeekly.Entry) {
        playing = true
        Task {
            if !(await SpotifyService.shared.play(uri: entry.trackID)) { NSSound.beep() }
            playing = false
        }
    }

    /// The heart: saves the song for the area it played in most, or takes it off
    /// (same as the welcome card's heart).
    private func toggle(_ entry: FocusMusicWeekly.Entry, pick: WelcomeSongOfYear.Pick) {
        if let existing = saved.songs.first(where: { $0.trackID == entry.trackID && $0.area == entry.area }) {
            saved.remove(existing)
        } else {
            _ = saved.savePlayed(trackID: entry.trackID, name: entry.name, artist: entry.artist,
                                 area: entry.area,
                                 blockName: YearlyOnRepeat.blockName(entry.trackID, from: pick.start, to: pick.end))
        }
    }
}

/// The switch, in Settings, General, "Focus timer".
struct MenuBarSongOfYearSettings: View {
    @AppStorage(MenuBarSongOfYear.key) private var isOn = true
    @AppStorage(MenuBarSongOfYear.copyKey) private var copyOn = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            toggle
            // The copy button on the row, under the row's own switch.
            Toggle("Copy button on the menu bar line (\u{201C}My song of 2026: \u{2026} (23 plays)\u{201D})", isOn: $copyOn)
                .padding(.leading, 20)
                .disabled(!isOn)
                .help("A small copy button on the menu bar line puts \u{201C}My song of 2026: song by artist (23 plays)\u{201D} on the clipboard, to paste into a message. Right-click the line for a version with the Spotify link. Nothing is sent anywhere.")
        }
    }

    private var toggle: some View {
        Toggle("Show the song of the year in the menu bar panel around New Year", isOn: $isOn)
            .help("From 20 Dec to 14 Jan, the menu bar panel shows the year's most replayed focus song under the idle timer, with play and a heart. × hides it for that year here and on the welcome screen. Needs \u{201C}Remember what played in each block\u{201D} (Focus screen) and the \u{201C}Your year\u{201D} card's On repeat switch (Review screen).")
    }
}

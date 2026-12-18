import SwiftUI
import AppKit

// MARK: - "Song of the year" on the Today screen

/// Song of the year on Today (28 Nov): around New Year, a small "Song of 2026" panel on the Today
/// screen with the year's most replayed focus song and the runner-up, each with a play button and a
/// heart, so the main window has it too and not just the welcome screen and the menu bar panel.
/// It's the same song as the welcome screen's "Your song of 2026" card (TapIn/WelcomeSongOfYear.swift),
/// the menu bar line (Views/Today/MenuBarSongOfYear.swift) and the "On repeat" tile on the Review
/// screen's "Your year" card (Views/YearlyOnRepeat.swift): the one that played most (twice or more)
/// in the focus blocks that started that year, from "Remember what played in each block"
/// (Services/FocusMusicPlayed.swift). The heart saves a song to "Songs that kept you going" for the
/// area it played in most, or takes it off.
///
/// When it shows: the same window as the welcome card (20 Dec to 31 Dec for this year, "so far"
/// until the 31st; 1 Jan to 14 Jan for the year just ended; or all year with the welcome card's
/// "Show it any time of year"). × shares the welcome card's answer (welcome.songOfYearClosed), so
/// closing it here, on the welcome screen or in the menu bar hides all three for that year.
/// "Your year" opens the Review screen. Follows "Remember what played in each block" and the
/// "Your year" card's On repeat switch, so it never switches anything on by itself.
/// Switch: Settings, General, "Focus timer": "Show the song of the year on Today around New Year"
/// (UserDefaults today.songOfYear, on). Only reads what's already written down; nothing new is
/// stored or goes online; Tap In untouched.
@MainActor
enum TodaySongOfYear {
    static let key = "today.songOfYear"
    /// The Copy button in the panel's corner (28 Nov). On by default.
    static let copyKey = "today.songOfYear.copy"

    /// The line Copy puts on the clipboard, to paste into a message:
    /// "My song of 2026: Holocene by Bon Iver (23 plays)", with "so far" until the 31st.
    /// withLink adds the song's Spotify link on a second line (right-click, "Copy with Spotify link").
    static func shareText(_ pick: WelcomeSongOfYear.Pick, withLink: Bool = false) -> String {
        let top = pick.top
        let when = pick.soFar ? "My song of \(String(pick.year)) so far" : "My song of \(String(pick.year))"
        var text = when + ": " + top.name + (top.artist.isEmpty ? "" : " by " + top.artist)
            + " (\(top.plays) plays)"
        if withLink, let link = spotifyLink(top.trackID) { text += "\n" + link }
        return text
    }

    /// An open.spotify.com link for a spotify:track: address, or nil for anything else.
    static func spotifyLink(_ trackID: String) -> String? {
        let prefix = "spotify:track:"
        guard trackID.hasPrefix(prefix), trackID.count > prefix.count else { return nil }
        return "https://open.spotify.com/track/" + String(trackID.dropFirst(prefix.count))
    }

    /// The year's song for Today, or nil when there's nothing to show.
    /// Same counting and window as WelcomeSongOfYear.pick(), with Today's own switch
    /// (the welcome card's switch doesn't hide this one); the × answer is shared.
    static func pick(now: Date = Date()) -> WelcomeSongOfYear.Pick? {
        let d = UserDefaults.standard
        guard d.object(forKey: key) as? Bool ?? true, YearlyOnRepeat.isOn,
              let y = WelcomeSongOfYear.year(now: now),
              d.string(forKey: WelcomeSongOfYear.closedKey) != String(y) else { return nil }
        let cal = Calendar.current
        guard let start = cal.date(from: DateComponents(year: y, month: 1, day: 1)) else { return nil }
        let end = YearlyOnRepeat.end(of: start)
        let blocks = YearlyOnRepeat.blocks(from: start, to: end)
        guard !blocks.isEmpty else { return nil }
        // Counted the same way as the "Your year" card's tile, the welcome card and the menu bar.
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

/// The panel on Today. Shows nothing when there's nothing to show.
@MainActor
struct TodaySongOfYearPanel: View {
    @EnvironmentObject var router: Router
    @ObservedObject private var played = FocusMusicPlayed.shared
    @ObservedObject private var saved = FocusMusicSaved.shared
    @AppStorage(TodaySongOfYear.key) private var isOn = true
    @AppStorage(WelcomeSongOfYear.anyTimeKey) private var anyTime = false
    /// Shared with the welcome card and the menu bar line: × in any of them hides all three for that year.
    @AppStorage(WelcomeSongOfYear.closedKey) private var closed = ""
    @AppStorage(YearlyOnRepeat.key) private var yearlyOn = true
    @AppStorage(TodaySongOfYear.copyKey) private var copyOn = true
    /// Which song's play button is waiting on Spotify.
    @State private var playingID: String?
    /// True for two seconds after Copy, so the button shows a tick.
    @State private var copied = false

    var body: some View {
        // Reads the observed values so the panel follows them.
        let _ = (played.blocks.count, played.isOn, saved.songs.count, saved.isOn,
                 isOn, anyTime, closed, yearlyOn)
        Group {
            if let pick = TodaySongOfYear.pick() {
                panel(pick)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: closed)
    }

    private func panel(_ pick: WelcomeSongOfYear.Pick) -> some View {
        let title = pick.soFar ? "Song of \(String(pick.year)) so far" : "Song of \(String(pick.year))"
        return Panel(title) {
            HStack(spacing: 8) {
                if copyOn {
                    Button {
                        copy(pick)
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(copied ? Theme.accent : .secondary)
                    .help("Copy \u{201C}\(TodaySongOfYear.shareText(pick))\u{201D} to paste into a message. Right-click for a version with the Spotify link.")
                    .contextMenu {
                        Button("Copy") { copy(pick) }
                        if TodaySongOfYear.spotifyLink(pick.top.trackID) != nil {
                            Button("Copy with Spotify link") { copy(pick, withLink: true) }
                        }
                    }
                    .accessibilityLabel(copied ? "Copied" : "Copy the song of the year as text")
                }
                Button("Your year") { router.pane = .review }
                    .buttonStyle(.link)
                    .help("The \u{201C}Your year\u{201D} card on the Review screen, with the top song of each month")
                Button {
                    closed = String(pick.year)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Hide it for \(String(pick.year)) (on the welcome screen and in the menu bar too)")
                .accessibilityLabel("Hide the song of the year")
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                songRow(pick.top, pick: pick, isTop: true)
                Text("The most replayed song in your focus blocks"
                     + (pick.topLastYearToo ? " · top last year too" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(YearlyOnRepeat.mayBeCutShortFrom(pick.start) ? YearlyOnRepeat.cutShortNote : "")
                if let second = pick.runnerUp {
                    Divider()
                    songRow(second, pick: pick, isTop: false)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// One song: a badge (star for the top song, "2" for the runner-up), name, artist and plays,
    /// then play and the heart.
    private func songRow(_ entry: FocusMusicWeekly.Entry, pick: WelcomeSongOfYear.Pick, isTop: Bool) -> some View {
        let color = entry.area?.color ?? Theme.accent
        let isSaved = saved.isSaved(entry.trackID, area: entry.area)
        let areaName = FocusMusicSaved.areaName(entry.area)
        let size: CGFloat = isTop ? 30 : 22
        return HStack(spacing: 10) {
            Group {
                if isTop {
                    Image(systemName: "star.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                } else {
                    Text("2")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(color)
                }
            }
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: isTop ? 8 : 6)
                .fill(isTop ? color : color.opacity(0.15)))
            .frame(width: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(isTop ? entry.name : "Runner-up: " + entry.name)
                    .font(isTop ? .body.weight(.semibold) : .callout)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 4) {
                    if let area = entry.area {
                        Circle().fill(area.color).frame(width: 6, height: 6)
                    }
                    Text((entry.artist.isEmpty ? "" : entry.artist + " · ") + FocusMusicWeekly.count(entry))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .help(YearlyOnRepeat.title(entry) + ", " + FocusMusicWeekly.count(entry))
            Spacer(minLength: 6)
            Button {
                play(entry)
            } label: {
                if playingID == entry.trackID {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "play.fill")
                }
            }
            .buttonStyle(.borderless)
            .disabled(playingID != nil)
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
        }
        .frame(minHeight: 28)
        .contextMenu {
            if saved.isOn {
                Button(isSaved ? "Take it off \(areaName)" : "Save for \(areaName)") {
                    toggle(entry, pick: pick)
                }
            }
            Button("Play in Spotify") { play(entry) }
            if copyOn && isTop {
                Button("Copy \u{201C}My song of \(String(pick.year))\u{201D}") { copy(pick) }
                if TodaySongOfYear.spotifyLink(entry.trackID) != nil {
                    Button("Copy with Spotify link") { copy(pick, withLink: true) }
                }
            }
            Button("Your year") { router.pane = .review }
            Divider()
            Button("Hide for \(String(pick.year))") { closed = String(pick.year) }
        }
    }

    /// Copy: puts the share line on the clipboard and shows a tick for two seconds.
    private func copy(_ pick: WelcomeSongOfYear.Pick, withLink: Bool = false) {
        MacActions.copyToClipboard(TodaySongOfYear.shareText(pick, withLink: withLink))
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeOut(duration: 0.15)) { copied = false }
        }
    }

    private func play(_ entry: FocusMusicWeekly.Entry) {
        playingID = entry.trackID
        Task {
            if !(await SpotifyService.shared.play(uri: entry.trackID)) { NSSound.beep() }
            playingID = nil
        }
    }

    /// The heart: saves the song for the area it played in most, or takes it off
    /// (same as the welcome card's and the menu bar's heart).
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
struct TodaySongOfYearSettings: View {
    @AppStorage(TodaySongOfYear.key) private var isOn = true
    @AppStorage(TodaySongOfYear.copyKey) private var copyOn = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            toggle
            // The Copy button in the panel's corner, under the panel's own switch.
            Toggle("Copy button on the panel (\u{201C}My song of 2026: \u{2026} (23 plays)\u{201D})", isOn: $copyOn)
                .padding(.leading, 20)
                .disabled(!isOn)
                .help("A Copy button in the Today panel's corner puts \u{201C}My song of 2026: song by artist (23 plays)\u{201D} on the clipboard, to paste into a message. Right-click it for a version with the Spotify link. Nothing is sent anywhere.")
        }
    }

    private var toggle: some View {
        Toggle("Show the song of the year on Today around New Year", isOn: $isOn)
            .help("From 20 Dec to 14 Jan, the Today screen shows a small panel with the year's most replayed focus song and the runner-up, with play and a heart. × hides it for that year here, on the welcome screen and in the menu bar. Needs \u{201C}Remember what played in each block\u{201D} (Focus screen) and the \u{201C}Your year\u{201D} card's On repeat switch (Review screen).")
    }
}

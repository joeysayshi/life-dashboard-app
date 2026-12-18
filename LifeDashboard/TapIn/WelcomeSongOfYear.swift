import SwiftUI
import AppKit

// MARK: - "Song of the year" on the welcome screen

/// Song of the year (28 Nov): around New Year, the welcome screen shows the year's most replayed
/// focus song as its own small card under Today's habits, with a play button and a heart, so the
/// song that carried you through the year is one click away when you tap in. It's the same song as
/// the "On repeat" tile on the Review screen's "Your year" card (Views/YearlyOnRepeat.swift): the
/// one that played most (twice or more) in the focus blocks that started that year, from
/// "Remember what played in each block" (Services/FocusMusicPlayed.swift). The heart saves it to
/// "Songs that kept you going" for the area it played in most, or takes it off. A second line names
/// the runner-up, and "top last year too" shows when it was also last year's song.
///
/// When it shows: from 20 Dec to 31 Dec it's this year's song ("so far" until the 31st), and from
/// 1 Jan to 14 Jan it's the year that just ended. "Your year" opens the Review screen. × hides it
/// for that year. "Show it any time of year" (off) shows the year so far all year round.
/// Only reads what's already written down; follows the "Your year" card's own switch
/// ("Show the year's most replayed focus song") and "Remember what played in each block", so it
/// never switches anything on by itself.
/// Switches: Tap In screen, "Customise the welcome screen", Today's habits:
/// "Show the song of the year around New Year" (UserDefaults welcome.songOfYear, on) and
/// "Show it any time of year" (welcome.songOfYearAnyTime, off). welcome.songOfYearClosed keeps
/// the year closed with ×. Kept on this Mac only, nothing goes online; Tap In untouched.
/// Copy (28 Nov): a Copy button before "Your year" puts "My song of 2026: … (23 plays)" on the
/// clipboard (the same text as the Today panel's Copy, TodaySongOfYear.shareText); right-click
/// it, or the song, for "Copy with Spotify link". Switch welcome.songOfYearCopy (on), indented
/// under the card's switch in "Customise the welcome screen".
@MainActor
enum WelcomeSongOfYear {
    static let key = "welcome.songOfYear"
    /// The Copy button on the card (28 Nov). On by default.
    static let copyKey = "welcome.songOfYearCopy"
    static let anyTimeKey = "welcome.songOfYearAnyTime"
    static let closedKey = "welcome.songOfYearClosed"
    /// From this day in December the year's song shows.
    static let fromDecember = 20
    /// Until this day in January last year's song still shows.
    static let untilJanuary = 14

    /// What the card shows: the year, its top song and the runner-up.
    struct Pick {
        var year: Int
        var start: Date
        var end: Date
        var top: FocusMusicWeekly.Entry
        var runnerUp: FocusMusicWeekly.Entry?
        /// True while the year is still running (before 31 Dec).
        var soFar: Bool
        var topLastYearToo: Bool
    }

    /// The year to show today, or nil outside the New Year window.
    static func year(now: Date = Date()) -> Int? {
        let cal = Calendar.current
        let parts = cal.dateComponents([.year, .month, .day], from: now)
        guard let y = parts.year, let m = parts.month, let d = parts.day else { return nil }
        if m == 12 && d >= fromDecember { return y }
        if m == 1 && d <= untilJanuary { return y - 1 }
        if UserDefaults.standard.bool(forKey: anyTimeKey) { return y }
        return nil
    }

    /// The year's song, when there is one and the card isn't switched off or closed.
    static func pick(now: Date = Date()) -> Pick? {
        let d = UserDefaults.standard
        guard d.object(forKey: key) as? Bool ?? true, YearlyOnRepeat.isOn,
              let y = year(now: now) else { return nil }
        guard d.string(forKey: closedKey) != String(y) else { return nil }
        let cal = Calendar.current
        guard let start = cal.date(from: DateComponents(year: y, month: 1, day: 1)) else { return nil }
        let end = YearlyOnRepeat.end(of: start)
        let blocks = YearlyOnRepeat.blocks(from: start, to: end)
        guard !blocks.isEmpty else { return nil }
        // Counted the same way as the "Your year" card's tile.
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
        return Pick(year: y, start: start, end: end, top: top,
                    runnerUp: entries.dropFirst().first, soFar: soFar, topLastYearToo: lastYearToo)
    }

    static func shows() -> Bool { pick() != nil }
}

/// The card itself, under Today's habits. Shows nothing when there's nothing to show.
@MainActor
struct WelcomeSongOfYearRow: View {
    @ObservedObject private var played = FocusMusicPlayed.shared
    @ObservedObject private var saved = FocusMusicSaved.shared
    @AppStorage(WelcomeSongOfYear.key) private var isOn = true
    @AppStorage(WelcomeSongOfYear.anyTimeKey) private var anyTime = false
    @AppStorage(WelcomeSongOfYear.closedKey) private var closed = ""
    @AppStorage(YearlyOnRepeat.key) private var yearlyOn = true
    @AppStorage(WelcomeSongOfYear.copyKey) private var copyOn = true
    @State private var playing = false
    /// True for two seconds after Copy, so the button shows a tick.
    @State private var copied = false
    /// Closes the welcome screen (used by "Your year").
    let close: () -> Void

    var body: some View {
        // Reads the observed values so the card follows them.
        let _ = (played.blocks.count, played.isOn, saved.songs.count, saved.isOn,
                 isOn, anyTime, closed, yearlyOn)
        if let pick = WelcomeSongOfYear.pick() {
            card(pick)
                .transition(.opacity)
        }
    }

    private func card(_ pick: WelcomeSongOfYear.Pick) -> some View {
        let entry = pick.top
        let color = entry.area?.color ?? Theme.accent
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "star.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(color))
                VStack(alignment: .leading, spacing: 2) {
                    Text(pick.soFar ? "Your song of \(String(pick.year)) so far" : "Your song of \(String(pick.year))")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text("The most replayed song in your focus blocks"
                         + (pick.topLastYearToo ? " · top last year too" : ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(YearlyOnRepeat.mayBeCutShortFrom(pick.start) ? YearlyOnRepeat.cutShortNote : "")
                }
                Spacer(minLength: 8)
                if copyOn {
                    Button {
                        copy(pick)
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.callout)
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
                Button("Your year") {
                    Router.shared.pane = .review
                    close()
                    TapIn.openMainWindow()
                }
                .buttonStyle(.borderless)
                .font(.callout)
                .foregroundStyle(.secondary)
                .help("The \u{201C}Your year\u{201D} card on the Review screen, with the top song of each month")
                Button {
                    closed = String(pick.year)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Hide it for \(String(pick.year))")
                .accessibilityLabel("Hide the song of the year")
            }
            songRow(entry, pick: pick)
                .padding(.leading, 36)
            if let second = pick.runnerUp {
                Text("Runner-up: \(YearlyOnRepeat.title(second)), \(second.plays) plays")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, 36)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private func songRow(_ entry: FocusMusicWeekly.Entry, pick: WelcomeSongOfYear.Pick) -> some View {
        let isSaved = saved.isSaved(entry.trackID, area: entry.area)
        let areaName = FocusMusicSaved.areaName(entry.area)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                    .font(.body.weight(.semibold))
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
                if playing {
                    ProgressView().controlSize(.small)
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
        }
        .frame(minHeight: 26)
        .contextMenu {
            if saved.isOn {
                Button(isSaved ? "Take it off \(areaName)" : "Save for \(areaName)") {
                    toggle(entry, pick: pick)
                }
            }
            Button("Play in Spotify") { play(entry) }
            if copyOn {
                Divider()
                Button("Copy \u{201C}My song of \(String(pick.year))\u{201D}") { copy(pick) }
                if TodaySongOfYear.spotifyLink(entry.trackID) != nil {
                    Button("Copy with Spotify link") { copy(pick, withLink: true) }
                }
            }
        }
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

    /// The heart: saves the song for the area it played in most, or takes it off.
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

extension YearlyOnRepeat {
    /// Like mayBeCutShort, for a year given by its first day.
    static func mayBeCutShortFrom(_ start: Date) -> Bool {
        let all = FocusMusicPlayed.shared.blocks
        guard all.count >= FocusMusicPlayed.keepBlocks, let oldest = all.map(\.start).min() else { return false }
        return oldest > start
    }
}

/// The switches, inside "Customise the welcome screen", Today's habits.
struct WelcomeSongOfYearSettings: View {
    @AppStorage(WelcomeSongOfYear.key) private var isOn = true
    @AppStorage(WelcomeSongOfYear.anyTimeKey) private var anyTime = false
    @AppStorage(WelcomeSongOfYear.copyKey) private var copyOn = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                Label("Show the song of the year around New Year", systemImage: "star")
            }
            .help("From 20 Dec to 14 Jan, the welcome screen shows the year's most replayed focus song with play and a heart. Needs \u{201C}Remember what played in each block\u{201D} (Focus screen) and the \u{201C}Your year\u{201D} card's On repeat switch (Review screen).")
            if isOn {
                Toggle(isOn: $anyTime) {
                    Label("Show it any time of year", systemImage: "calendar")
                }
                .help("Shows the year so far all year round, not just around New Year.")
                .padding(.leading, 22)
                Toggle(isOn: $copyOn) {
                    Label("Copy button on the card", systemImage: "doc.on.doc")
                }
                .help("A Copy button on the card puts \u{201C}My song of 2026: song by artist (23 plays)\u{201D} on the clipboard, to paste into a message. Right-click it for a version with the Spotify link. Nothing is sent anywhere.")
                .padding(.leading, 22)
            }
        }
    }
}

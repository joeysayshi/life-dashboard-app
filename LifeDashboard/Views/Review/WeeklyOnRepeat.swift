import SwiftUI
import AppKit

// MARK: - "On repeat" in the weekly review

/// "On repeat" on the Review screen (28 Nov): the week's most replayed focus song, as a tile on the
/// "Your week" card right after "Focus time", with a play button and a heart. It counts the songs
/// that "Remember what played in each block" wrote down (Services/FocusMusicPlayed.swift) for the
/// focus blocks that started in the card's week (Monday to Sunday, the one picked with the arrows),
/// the same way as the Focus screen's "Most replayed this week" card (Services/FocusMusicWeekly.swift),
/// and shows the top song if it played twice or more. The heart saves it to "Songs that kept you
/// going" for the area it played in most, or takes it off.
///
/// The same song goes into "Copy as text" and Save to Journal ("On repeat: …"), and Joey hears it
/// when you ask how your week went (get_week). Only the last 30 blocks are remembered, so an old
/// week may have none. Nothing new is written down; it only reads the played lists.
/// Switch: Review screen, "Your week" card settings, "Show the week's most replayed focus song"
/// (on; UserDefaults weeklyReview.onRepeat; greyed out while "Remember what played in each block"
/// is off).
/// Copy (28 Nov): a copy icon on the tile puts "My most replayed focus song this week: Holocene by Bon Iver
/// (9 plays)" on the clipboard; right-click it for a version with the Spotify link. Switch indented
/// under the tile's own: "Copy button on the tile" (UserDefaults weeklyReview.onRepeatCopy, on).
/// Kept on this Mac only, nothing goes online; Tap In untouched.
@MainActor
enum WeeklyOnRepeat {
    static let key = "weeklyReview.onRepeat"
    /// The Copy button on the tile (28 Nov). On by default.
    static let copyKey = "weeklyReview.onRepeatCopy"

    /// Which week the share line talks about: "this week", or "the week of 16 Nov".
    static func shareWhen(_ week: WeekSummary) -> String {
        if week.isCurrent { return "this week" }
        return "the week of " + week.start.formatted(.dateTime.day().month(.abbreviated))
    }

    /// The line Copy puts on the clipboard, to paste into a message:
    /// "My most replayed focus song this week: Holocene by Bon Iver (9 plays)".
    /// withLink adds the song's Spotify link on a second line (right-click, "Copy with Spotify link"),
    /// the same link as the song of the year's Copy (TodaySongOfYear.spotifyLink).
    static func shareText(_ entry: FocusMusicWeekly.Entry, week: WeekSummary, withLink: Bool = false) -> String {
        var text = "My most replayed focus song " + shareWhen(week) + ": " + entry.name
            + (entry.artist.isEmpty ? "" : " by " + entry.artist) + " (\(entry.plays) plays)"
        if withLink, let link = TodaySongOfYear.spotifyLink(entry.trackID) { text += "\n" + link }
        return text
    }

    /// The switch on the card, and "Remember what played in each block" on the Focus screen.
    static var isOn: Bool {
        (UserDefaults.standard.object(forKey: key) as? Bool ?? true) && FocusMusicPlayed.shared.isOn
    }

    /// The card's week (Monday to Sunday): the blocks that started in it and played songs.
    static func blocks(_ week: WeekSummary) -> [FocusMusicPlayed.Block] {
        let start = week.start
        let end = Day.adding(7, to: start)
        return FocusMusicPlayed.shared.blocks.filter { $0.start >= start && $0.start < end && !$0.songs.isEmpty }
    }

    /// The week's most replayed song (twice or more), counted like the Focus screen's card.
    static func top(_ week: WeekSummary) -> FocusMusicWeekly.Entry? {
        guard isOn else { return nil }
        let blocks = blocks(week)
        guard !blocks.isEmpty else { return nil }
        // "now" inside the week, so FocusMusicWeekly's own start-of-week check keeps every block.
        let entries = FocusMusicWeekly.entries(blocks, now: week.start.addingTimeInterval(6 * 3600))
        return entries.first { $0.plays >= FocusMusicWeekly.fewestPlays }
    }

    /// "“Holocene” by Bon Iver"
    static func title(_ entry: FocusMusicWeekly.Entry) -> String {
        "\u{201C}\(entry.name)\u{201D}" + (entry.artist.isEmpty ? "" : " by \(entry.artist)")
    }

    /// A line for Copy as text and Save to Journal.
    static func textLine(_ week: WeekSummary) -> String? {
        guard let entry = top(week) else { return nil }
        return "On repeat: \(title(entry)), \(FocusMusicWeekly.count(entry))"
    }

    /// A line for Joey's get_week.
    static func joeyLine(_ week: WeekSummary) -> String? {
        guard let entry = top(week) else { return nil }
        let area = entry.area.map { ", mostly in \($0.title) blocks" } ?? ""
        let saved = FocusMusicSaved.shared.isSaved(entry.trackID, area: entry.area) ? " (already saved to the songs that kept the user going)" : ""
        return "Most replayed focus song that week: \(title(entry)), \(FocusMusicWeekly.count(entry))\(area)\(saved)."
    }
}

// MARK: - The tile

/// The tile on the "Your week" card, right after "Focus time". Hidden when no song played twice.
struct WeeklyOnRepeatTile: View {
    var week: WeekSummary
    @AppStorage(WeeklyOnRepeat.key) private var isOn = true
    @AppStorage(WeeklyOnRepeat.copyKey) private var copyOn = true
    @ObservedObject private var played = FocusMusicPlayed.shared
    @ObservedObject private var saved = FocusMusicSaved.shared
    @State private var playing = false
    /// True for two seconds after Copy, so the button shows a tick.
    @State private var copied = false

    var body: some View {
        if isOn, played.isOn, let entry = WeeklyOnRepeat.top(week) {
            tile(entry)
        }
    }

    private func tile(_ entry: FocusMusicWeekly.Entry) -> some View {
        let isSaved = saved.isSaved(entry.trackID, area: entry.area)
        let areaName = FocusMusicSaved.areaName(entry.area)
        return Surface(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Label("On repeat", systemImage: "repeat")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .help("The song that played most in this week's focus blocks. Or ask Joey \u{201C}what's been on repeat this week?\u{201D}")
                    Spacer(minLength: 4)
                    if copyOn {
                        Button {
                            copy(entry)
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .foregroundStyle(copied ? Theme.accent : Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(copied ? "Copied"
                              : "Copy \u{201C}\(WeeklyOnRepeat.shareText(entry, week: week))\u{201D} to paste into a message. Right-click for a version with the Spotify link.")
                        .contextMenu {
                            Button("Copy") { copy(entry) }
                            if TodaySongOfYear.spotifyLink(entry.trackID) != nil {
                                Button("Copy with Spotify link") { copy(entry, withLink: true) }
                            }
                        }
                        .accessibilityLabel(copied ? "Copied" : "Copy the week's most replayed song as text")
                    }
                    Button {
                        playing = true
                        Task {
                            if !(await SpotifyService.shared.play(uri: entry.trackID)) {
                                NSSound.beep()
                            }
                            playing = false
                        }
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
                            toggle(entry)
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
                Text(entry.name)
                    .font(.stat(20))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(WeeklyOnRepeat.title(entry))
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
        }
    }

    /// Copy: puts the share line on the clipboard and shows a tick for two seconds
    /// (same as the song of the year's Copy on Today).
    private func copy(_ entry: FocusMusicWeekly.Entry, withLink: Bool = false) {
        MacActions.copyToClipboard(WeeklyOnRepeat.shareText(entry, week: week, withLink: withLink))
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeOut(duration: 0.15)) { copied = false }
        }
    }

    /// The heart: saves the song for the area it played in most, or takes it off.
    private func toggle(_ entry: FocusMusicWeekly.Entry) {
        if let existing = saved.songs.first(where: { $0.trackID == entry.trackID && $0.area == entry.area }) {
            saved.remove(existing)
        } else {
            // The newest block it played in that week gives the saved song its block name.
            let blockName = WeeklyOnRepeat.blocks(week)
                .sorted { $0.start > $1.start }
                .first { block in block.songs.contains { $0.trackID == entry.trackID } }?.name ?? ""
            saved.savePlayed(trackID: entry.trackID, name: entry.name, artist: entry.artist,
                             area: entry.area, blockName: blockName)
        }
    }
}

// MARK: - The switch

/// The switch in the "Your week" card's settings, with the other row switches.
struct WeeklyOnRepeatSwitch: View {
    @AppStorage(WeeklyOnRepeat.key) private var isOn = true
    @AppStorage(WeeklyOnRepeat.copyKey) private var copyOn = true
    @ObservedObject private var played = FocusMusicPlayed.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            toggle
            // The Copy button on the tile, under the tile's own switch.
            Toggle("Copy button on the tile (\u{201C}My most replayed focus song this week: \u{2026} (9 plays)\u{201D})", isOn: $copyOn)
                .padding(.leading, 20)
                .disabled(!isOn || !played.isOn)
                .help("A copy button on the \u{201C}On repeat\u{201D} tile puts \u{201C}My most replayed focus song this week: song by artist (9 plays)\u{201D} on the clipboard, to paste into a message. Right-click it for a version with the Spotify link. Nothing is sent anywhere.")
        }
    }

    private var toggle: some View {
        Toggle("Show the week's most replayed focus song", isOn: $isOn)
            .disabled(!played.isOn)
            .help(played.isOn
                  ? "An \u{201C}On repeat\u{201D} tile next to Focus time, with play and a heart. Also adds a line to Copy as text, Save to Journal and what Joey knows about the week."
                  : "Needs \u{201C}Remember what played in each block\u{201D} (Focus screen, \u{201C}Music while focusing\u{201D})")
    }
}

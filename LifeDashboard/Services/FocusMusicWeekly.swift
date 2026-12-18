import SwiftUI
import AppKit

// MARK: - Most replayed this week

/// Most replayed this week (28 Nov): on the Focus screen, inside "Songs that kept you going" under
/// the saved songs, a short list of the songs that played most across this week's focus blocks.
/// It reads what "Remember what played in each block" wrote down (Services/FocusMusicPlayed.swift)
/// for blocks that started since the start of this week (Day.startOfWeek), counts the plays of each
/// song, and shows the top five that played twice or more, each with how many plays and in how many
/// blocks, a play button and a heart. The heart saves the song to "Songs that kept you going" for the
/// area it played in most (the latest block's area on a tie), or takes it off.
///
/// Nothing new is written down: it only reads the played lists. Switch: Focus screen, "Music while
/// focusing" panel, "Show the most replayed songs this week" (on; UserDefaults
/// focusMusic.weeklyTop). Kept on this Mac only, nothing goes online; Tap In untouched.
@MainActor
enum FocusMusicWeekly {
    static let key = "focusMusic.weeklyTop"
    /// How many songs the list shows, and how many plays make a song "replayed".
    static let limit = 5
    static let fewestPlays = 2

    /// One song across the week.
    struct Entry: Identifiable {
        var id: String { trackID }
        var trackID: String
        var name: String
        var artist: String
        var plays: Int
        var blocks: Int
        /// The area it played in most; nil for blocks with no area.
        var area: LifeArea?
        var lastPlayed: Date
    }

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    /// This week's blocks that played songs (the running one too), newest first.
    static func blocks(_ all: [FocusMusicPlayed.Block], now: Date = Date()) -> [FocusMusicPlayed.Block] {
        let start = Day.startOfWeek(now)
        return all.filter { $0.start >= start && !$0.songs.isEmpty }
    }

    /// Every song this week with its plays, most played first (then most blocks, then most recent).
    static func entries(_ all: [FocusMusicPlayed.Block], now: Date = Date()) -> [Entry] {
        var found: [String: Entry] = [:]
        // Plays per area for each song, and the newest block's area, to pick where a heart saves it.
        var areaPlays: [String: [String: Int]] = [:]
        var latestArea: [String: LifeArea?] = [:]
        var blockSeen: [String: Set<UUID>] = [:]
        // Oldest block first, so the newest name and artist spelling wins.
        for block in blocks(all, now: now).reversed() {
            for song in block.songs {
                let id = song.trackID
                var entry = found[id] ?? Entry(trackID: id, name: song.name, artist: song.artist,
                                               plays: 0, blocks: 0, area: nil, lastPlayed: song.at)
                entry.plays += 1
                entry.name = song.name
                if !song.artist.isEmpty { entry.artist = song.artist }
                entry.lastPlayed = max(entry.lastPlayed, song.at)
                found[id] = entry
                blockSeen[id, default: []].insert(block.id)
                areaPlays[id, default: [:]][block.area?.rawValue ?? "", default: 0] += 1
                latestArea[id] = block.area
            }
        }
        return found.values.map { entry -> Entry in
            var entry = entry
            entry.blocks = blockSeen[entry.trackID]?.count ?? 1
            let counts = areaPlays[entry.trackID] ?? [:]
            let latest = latestArea[entry.trackID] ?? nil
            let best = counts.values.max() ?? 0
            let latestKey = latest?.rawValue ?? ""
            if counts[latestKey] == best {
                entry.area = latest
            } else if let key = counts.first(where: { $0.value == best })?.key {
                entry.area = LifeArea(rawValue: key)
            }
            return entry
        }
        .sorted {
            if $0.plays != $1.plays { return $0.plays > $1.plays }
            if $0.blocks != $1.blocks { return $0.blocks > $1.blocks }
            return $0.lastPlayed > $1.lastPlayed
        }
    }

    /// The list: songs played at least twice this week, top five.
    static func top(_ all: [FocusMusicPlayed.Block], now: Date = Date()) -> [Entry] {
        Array(entries(all, now: now).filter { $0.plays >= fewestPlays }.prefix(limit))
    }

    /// "4 plays in 3 blocks"
    static func count(_ entry: Entry) -> String {
        "\(entry.plays) plays" + (entry.blocks > 1 ? " in \(entry.blocks) blocks" : " in one block")
    }
}

// MARK: - The switch

/// The switch, inside the Focus screen's "Music while focusing" panel, under "Remember what played
/// in each block" (which it reads from).
struct FocusMusicWeeklySettings: View {
    @AppStorage(FocusMusicWeekly.key) private var isOn = true
    @ObservedObject private var played = FocusMusicPlayed.shared

    var body: some View {
        Toggle("Show the most replayed songs this week", isOn: $isOn)
            .disabled(!played.isOn)
            .help(played.isOn
                  ? "Under \u{201C}Songs that kept you going\u{201D}: the songs that played most across this week's focus blocks, with play and a heart"
                  : "Needs \u{201C}Remember what played in each block\u{201D}")
    }
}

// MARK: - Focus screen

/// "Most replayed this week", inside "Songs that kept you going" on the Focus screen, under the saved
/// songs. Shows once this week has a block whose music was written down.
struct FocusMusicWeeklySection: View {
    @AppStorage(FocusMusicWeekly.key) private var isOn = true
    @ObservedObject private var played = FocusMusicPlayed.shared
    @ObservedObject private var saved = FocusMusicSaved.shared
    @State private var playing: String?

    var body: some View {
        let week = FocusMusicWeekly.blocks(played.blocks)
        if isOn, played.isOn, !week.isEmpty {
            let top = FocusMusicWeekly.top(played.blocks)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "repeat")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 16)
                    Text("Most replayed this week")
                        .font(.subheadline.weight(.semibold))
                        .help("Or ask Joey \u{201C}what's been on repeat this week?\u{201D}, then \u{201C}save the top one\u{201D}")
                    Spacer(minLength: 6)
                    Text("\(week.count) block\(week.count == 1 ? "" : "s") since \(Day.startOfWeek().formatted(.dateTime.weekday(.wide)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if top.isEmpty {
                    Text("Nothing has played twice across this week's blocks yet. Songs that come back show here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(Array(top.enumerated()), id: \.element.id) { offset, entry in
                        row(entry, number: offset + 1)
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
        }
    }

    private func row(_ entry: FocusMusicWeekly.Entry, number: Int) -> some View {
        let isSaved = saved.isSaved(entry.trackID, area: entry.area)
        let areaName = FocusMusicSaved.areaName(entry.area)
        return HStack(spacing: 10) {
            Text("\(number)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 4) {
                    if let area = entry.area {
                        Circle().fill(area.color).frame(width: 6, height: 6)
                    }
                    Text((entry.artist.isEmpty ? "" : entry.artist + " · ") + FocusMusicWeekly.count(entry))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 6)
            Button {
                playing = entry.id
                Task {
                    if !(await SpotifyService.shared.play(uri: entry.trackID)) {
                        NSSound.beep()
                    }
                    playing = nil
                }
            } label: {
                if playing == entry.id {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "play.fill")
                }
            }
            .buttonStyle(.borderless)
            .disabled(playing != nil)
            .help("Play \u{201C}\(entry.name)\u{201D} in Spotify")
            if saved.isOn {
                Button {
                    toggle(entry)
                } label: {
                    Image(systemName: isSaved ? "heart.fill" : "heart")
                        .foregroundStyle(isSaved ? Color.pink : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(isSaved ? "Saved for \(areaName). Click to take it off."
                      : "Save it: it kept you going in \(areaName)")
                .accessibilityLabel(isSaved ? "Saved song, remove" : "Save this song")
            }
        }
        .frame(minHeight: 26)
    }

    /// The heart: saves the song for the area it played in most, or takes it off.
    private func toggle(_ entry: FocusMusicWeekly.Entry) {
        if let existing = saved.songs.first(where: { $0.trackID == entry.trackID && $0.area == entry.area }) {
            saved.remove(existing)
        } else {
            // The newest block it played in gives the saved song its block name.
            let blockName = FocusMusicWeekly.blocks(played.blocks)
                .first { block in block.songs.contains { $0.trackID == entry.trackID } }?.name ?? ""
            saved.savePlayed(trackID: entry.trackID, name: entry.name, artist: entry.artist,
                             area: entry.area, blockName: blockName)
        }
    }
}

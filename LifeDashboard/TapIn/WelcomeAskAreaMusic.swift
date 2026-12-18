import SwiftUI

// MARK: - "Music for Mind?" on the welcome screen's Ask Joey

/// "Music for Mind?" (27 Nov): when a focus area has saved songs ("Songs that kept you going" on the
/// Focus screen) but no music of its own chosen in "Different music for each area", the welcome
/// screen's Ask Joey shows a starter chip in that area's colour. One click asks Joey to use those
/// saved songs as the area's music ("Use my saved Mind songs as the music for my Mind focus
/// blocks"), through his set_area_music tool (Services/FocusMusicAreasJoey.swift), so he confirms it
/// and "undo that" puts it back. The chip goes once the area has a choice.
/// Only one area is offered at a time: the one with the most saved songs (at least three, so it's a
/// real little mix), newest save first on a tie. Right-click the chip for "Not for Mind" (that area
/// is never offered again) or "Show the music choices" (opens the Focus screen).
/// Needs Music while focusing, "Different music for each area" and "Joey can set each area's
/// music" to be on, so it never switches anything on behind your back.
/// Mac-only settings in UserDefaults: welcome.askAreaMusic (the chip, on; switch in "Customise the
/// welcome screen", Ask Joey) and welcome.askAreaMusicSkipped (areas you said no to). Nothing new
/// goes online; Tap In untouched.
@MainActor
enum WelcomeAskAreaMusic {
    static let starterKey = "welcome.askAreaMusic"
    static let skippedKey = "welcome.askAreaMusicSkipped"
    /// Fewest saved songs before an area is offered.
    static let fewestSongs = 3

    static var starterOn: Bool { UserDefaults.standard.object(forKey: starterKey) as? Bool ?? true }

    /// Areas you've said "Not for …" to.
    /// Stored as area names joined by commas ("mind,work").
    static var skipped: Set<String> {
        Set((UserDefaults.standard.string(forKey: skippedKey) ?? "").split(separator: ",").map(String.init))
    }

    /// The area to offer, or nil when nothing should show.
    static func area() -> LifeArea? {
        guard starterOn, FocusMusicAreasJoey.isOn, FocusMusic.shared.isOn else { return nil }
        let areas = FocusMusicAreas.shared
        guard areas.isOn else { return nil }
        let saved = FocusMusicSaved.shared
        let skip = skipped
        let open = LifeArea.allCases.compactMap { area -> (area: LifeArea, count: Int, newest: Date)? in
            guard areas.choices[area] == nil, !skip.contains(area.rawValue) else { return nil }
            let songs = saved.list(for: area)
            guard songs.count >= fewestSongs else { return nil }
            return (area, songs.count, songs.map(\.savedAt).max() ?? .distantPast)
        }
        return open.max { a, b in a.count == b.count ? a.newest < b.newest : a.count < b.count }?.area
    }

    /// The chip's words: "Music for Mind?"
    static func chipText(_ area: LifeArea) -> String { "Music for \(area.title)?" }

    /// What the chip asks Joey. Starts with "Use" so the instant "play my … songs" words don't catch it
    /// and start the mix instead.
    static func question(_ area: LifeArea) -> String {
        "Use my saved \(area.title) songs as the music for my \(area.title) focus blocks"
    }

    /// The chip's hover text.
    static func help(_ area: LifeArea) -> String {
        let count = FocusMusicSaved.shared.list(for: area).count
        return "\(area.title) blocks have no music of their own yet. Joey can set them to play your \(count) saved \(area.title) songs, one after another (say \u{201C}undo that\u{201D} to put it back). Right-click for more."
    }

    /// Never offer this area again (until "Offer them again" in "Customise the welcome screen").
    static func skip(_ area: LifeArea) {
        var list = skipped
        list.insert(area.rawValue)
        UserDefaults.standard.set(list.sorted().joined(separator: ","), forKey: skippedKey)
    }

}

/// The switch and "offer them all again", inside WelcomeAskSettings.
struct WelcomeAskAreaMusicSettings: View {
    @AppStorage(WelcomeAskAreaMusic.starterKey) private var on = true
    // Watched so the "Offer them again" line redraws.
    @AppStorage(WelcomeAskAreaMusic.skippedKey) private var skippedText = ""
    let enabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $on) {
                Label("\u{201C}Music for Mind?\u{201D} when an area has saved songs but no music", systemImage: "music.note")
            }
            .disabled(!enabled)
            .help("Adds a chip in the area's colour when a focus area has at least \(WelcomeAskAreaMusic.fewestSongs) saved songs (\u{201C}Songs that kept you going\u{201D}) but nothing chosen in \u{201C}Different music for each area\u{201D}. One click asks Joey to use those songs for that area's blocks. Needs Music while focusing and \u{201C}Joey can set each area's music\u{201D} on the Focus screen.")
            let skipped = Set(skippedText.split(separator: ",").map(String.init))
            if !skipped.isEmpty {
                HStack(spacing: 8) {
                    let names = LifeArea.allCases.filter { skipped.contains($0.rawValue) }.map(\.title)
                    Text("Not offered for \(names.joined(separator: ", ")).")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Offer them again") { skippedText = "" }
                    .buttonStyle(.borderless)
                    .font(.callout)
                }
                .padding(.leading, 28)
            }
        }
    }
}

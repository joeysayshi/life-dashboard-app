import SwiftUI

// MARK: - Music for each area

/// Music per area: each focus area (Health, Work, Mind…) can have its own Spotify playlist, album,
/// song or artist for "Music while focusing". A block on Mind plays Mind's music, a block on Work
/// plays Work's, and a block with no area, or an area with nothing chosen, plays the main choice in
/// the "Music while focusing" panel. Optionally, changing the block's area while it runs changes the
/// music too. Mac-only settings in UserDefaults (focusMusic.perArea, focusMusic.followArea,
/// focusMusic.areas). Nothing goes online; FocusMusic does the playing through the Spotify app.
@MainActor
final class FocusMusicAreas: ObservableObject {
    static let shared = FocusMusicAreas()

    /// One area's music, as a Spotify address and a name to show.
    struct Choice: Codable, Equatable {
        var uri: String
        var name: String
    }

    private enum K {
        static let on = "focusMusic.perArea"
        static let follow = "focusMusic.followArea"
        static let areas = "focusMusic.areas"
    }

    /// Use each area's own music when it has one.
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: K.on) } }
    /// Change the music when the running block's area is changed.
    @Published var followsArea: Bool { didSet { defaults.set(followsArea, forKey: K.follow) } }
    @Published private(set) var choices: [LifeArea: Choice] = [:]

    private let defaults = UserDefaults.standard

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [K.on: true, K.follow: true])
        isOn = d.bool(forKey: K.on)
        followsArea = d.bool(forKey: K.follow)
        if let data = d.data(forKey: K.areas),
           let saved = try? JSONDecoder().decode([String: Choice].self, from: data) {
            for (key, choice) in saved {
                if let area = LifeArea(rawValue: key), !choice.uri.isEmpty { choices[area] = choice }
            }
        }
    }

    /// The music for a block on this area, or nil to use the main choice.
    func choice(for area: LifeArea?) -> Choice? {
        guard isOn, let area else { return nil }
        return choices[area]
    }

    /// True when at least one area has its own music and the switch is on.
    var hasAny: Bool { isOn && !choices.isEmpty }

    func set(_ area: LifeArea, uri: String, name: String) {
        choices[area] = Choice(uri: uri, name: name)
        save()
    }

    /// Back to the main choice for this area.
    func clear(_ area: LifeArea) {
        choices[area] = nil
        save()
    }

    /// Takes a Spotify link or spotify: address for an area. False if it isn't one.
    @discardableResult
    func useLink(_ text: String, for area: LifeArea) -> Bool {
        guard let found = ArrivalMusic.address(from: text) else { return false }
        let known = SpotifyWeb.shared.playlists.first { $0.uri == found.uri }?.name
        set(area, uri: found.uri, name: known ?? "A Spotify \(found.kind) from a link")
        return true
    }

    private func save() {
        var out: [String: Choice] = [:]
        for (area, choice) in choices { out[area.rawValue] = choice }
        if let data = try? JSONEncoder().encode(out) { defaults.set(data, forKey: K.areas) }
    }
}

// MARK: - In the "Music while focusing" panel

/// The "Music for each area" part of the Focus screen's "Music while focusing" panel: a row per area
/// with what it plays, a Choose menu and a play button to try it.
struct FocusMusicAreasSection: View {
    @ObservedObject private var areas = FocusMusicAreas.shared
    @ObservedObject private var music = FocusMusic.shared
    @ObservedObject private var web = SpotifyWeb.shared
    @ObservedObject private var arrival = ArrivalMusic.shared
    // For the "Your saved songs" choice and its count (Services/FocusMusicAreaSongs.swift).
    @ObservedObject private var saved = FocusMusicSaved.shared
    @State private var linkFor: LifeArea?
    @State private var link = ""
    @State private var linkProblem = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Different music for each area", isOn: $areas.isOn)
                .help("A block on an area plays that area's music; areas with nothing chosen play the music above")
            if areas.isOn {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(LifeArea.allCases) { area in
                        row(area)
                        if linkFor == area { linkField(area) }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
                Toggle("Change the music if I change the block's area", isOn: $areas.followsArea)
                    .help("Picking another area for the running block switches to that area's music")
            }
        }
    }

    private func row(_ area: LifeArea) -> some View {
        let choice = areas.choices[area]
        let playingHere = music.startedByUs && music.playingArea == area
        return HStack(spacing: 10) {
            Image(systemName: area.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(area.color))
            Text(area.title)
                .font(.body.weight(.medium))
                .frame(width: 64, alignment: .leading)
            Text(FocusMusicAreas.label(for: choice, area: area))
                .foregroundStyle(choice == nil ? Color.secondary : Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            if playingHere {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(area.color)
                    .help("Playing for this block")
            }
            Spacer(minLength: 6)
            Menu {
                if !web.playlists.isEmpty {
                    Section("Your playlists") {
                        ForEach(web.playlists.prefix(40)) { playlist in
                            Button(playlist.name) { areas.set(area, uri: playlist.uri, name: playlist.name) }
                        }
                    }
                }
                // The area's own saved songs, played one after another (Services/FocusMusicAreaSongs.swift).
                Section("Songs that kept you going") {
                    Button(FocusMusicAreas.menuLabel(for: area)) { areas.useSavedSongs(for: area) }
                        .disabled(areas.playsSavedSongs(area))
                }
                if !arrival.uri.isEmpty {
                    Button("Same as Arrival music (\(arrival.name))") {
                        areas.set(area, uri: arrival.uri, name: arrival.name)
                    }
                }
                Button("Paste a Spotify link…") {
                    link = ""
                    linkProblem = false
                    linkFor = area
                }
                if choice != nil {
                    Divider()
                    Button("Same as the music above") { areas.clear(area) }
                }
            } label: {
                Text("Choose")
            }
            .fixedSize()
            .help("Pick what plays while you focus on \(area.title)")
            Button {
                Task { await music.tryArea(area) }
            } label: {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.borderless)
            .disabled(choice == nil || music.isStarting
                      || (areas.playsSavedSongs(area) && saved.list(for: area).isEmpty))
            .help(choice == nil ? "Nothing chosen for \(area.title) yet" : "Play \(area.title)'s music now")
        }
        .frame(minHeight: 28)
    }

    private func linkField(_ area: LifeArea) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("https://open.spotify.com/playlist/…", text: $link)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { useLink(area) }
                Button("Use") { useLink(area) }
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Cancel") { linkFor = nil }
            }
            Text(linkProblem ? "That isn't a Spotify playlist, album, song or artist link."
                 : "Music for \(area.title). In Spotify, click ··· on a playlist, then Share, Copy link to playlist.")
                .font(.callout)
                .foregroundStyle(linkProblem ? Theme.warn : Color.secondary)
        }
        .padding(.leading, 34)
    }

    private func useLink(_ area: LifeArea) {
        if areas.useLink(link, for: area) {
            linkFor = nil
            linkProblem = false
        } else {
            linkProblem = true
        }
    }
}

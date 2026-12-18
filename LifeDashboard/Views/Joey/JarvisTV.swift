import SwiftUI

// MARK: - Full-screen Joey on a TV (14 Dec)

/// Joey asked for a TV just for Life Dashboard. However it ends up connected (HDMI or AirPlay as a
/// second display), full-screen Joey can open on that screen, in real full screen, so the Studio
/// Display stays free for work. UserDefaults jarvis.tv.screen holds the screen's name; empty
/// (the default) is the main screen as before. If that screen isn't connected, it opens on the main
/// screen. The window's remembered size and place ("JoeyWindow") are only used on the main screen.
///
/// Standby can also show today at a glance under the clock (JarvisStandbyGlance): the briefing's
/// lines (weather, events, reminders, tasks, parcels, mail; JarvisBriefing.make), the focus
/// timer when it's running and what Spotify is playing. Switch jarvis.standbyGlance (off). All of
/// it is already on this Mac; nothing new is fetched or sent.
///
/// Both are in Settings, Joey ("Full-screen Joey look"), in JarvisStageSettingsView.
enum JarvisTV {
    nonisolated static let screenKey = "jarvis.tv.screen"
    nonisolated static let glanceKey = "jarvis.standbyGlance"

    /// The chosen screen, if it's connected; nil means the main screen.
    @MainActor static var screen: NSScreen? {
        let name = UserDefaults.standard.string(forKey: screenKey) ?? ""
        guard !name.isEmpty else { return nil }
        // A projector in desk mode draws on the desk; Joey opens on the main screen meanwhile.
        if JarvisProjector.shared.mode == .desk { return nil }
        return NSScreen.screens.first { $0.localizedName == name }
    }
}

/// Under the standby clock: today at a glance, the focus timer and what's playing.
struct JarvisStandbyGlance: View {
    var now: Date
    @ObservedObject private var spotify = SpotifyService.shared
    @ObservedObject private var focus = FocusTimer.shared

    var body: some View {
        let briefing = JarvisBriefing.make(now: now)
        HStack(alignment: .top, spacing: 56) {
            if !briefing.lines.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text(briefing.title.uppercased()).font(JarvisStyle.label(10)).tracking(4)
                        .foregroundStyle(JarvisStyle.cyan.opacity(0.7))
                    ForEach(briefing.lines.prefix(6)) { line in
                        HStack(spacing: 10) {
                            Image(systemName: line.symbol).frame(width: 20)
                            Text(line.text).lineLimit(1)
                        }
                        .font(.system(size: 16, weight: .light))
                        .foregroundStyle(line.important ? JarvisStyle.amber : JarvisStyle.text)
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
            }
            if focus.status != .idle {
                VStack(alignment: .leading, spacing: 6) {
                    Text(focus.phase == .focus ? "FOCUS" : "BREAK").font(JarvisStyle.label(10)).tracking(4)
                        .foregroundStyle(JarvisStyle.cyan.opacity(0.7))
                    Text(Duration.seconds(max(0, focus.remaining)).formatted(.time(pattern: .minuteSecond)))
                        .font(.system(size: 40, weight: .ultraLight, design: .rounded)).monospacedDigit()
                        .foregroundStyle(JarvisStyle.text)
                    if !focus.label.isEmpty {
                        Text(focus.label).font(.system(size: 13, weight: .light)).foregroundStyle(JarvisStyle.dim).lineLimit(1)
                    }
                    if focus.status == .paused {
                        Text("PAUSED").font(JarvisStyle.label(9)).tracking(2).foregroundStyle(JarvisStyle.amber)
                    }
                }
            }
            if let track = spotify.now, track.isPlaying {
                HStack(spacing: 12) {
                    AsyncImage(url: URL(string: track.artworkURL)) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: "music.note").foregroundStyle(JarvisStyle.dim)
                    }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(JarvisStyle.cyan.opacity(0.3)))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("NOW PLAYING").font(JarvisStyle.label(10)).tracking(4).foregroundStyle(JarvisStyle.cyan.opacity(0.7))
                        Text(track.name).font(.system(size: 16, weight: .regular)).foregroundStyle(JarvisStyle.text).lineLimit(1)
                        Text(track.artist).font(.system(size: 13, weight: .light)).foregroundStyle(JarvisStyle.dim).lineLimit(1)
                    }
                    .frame(maxWidth: 260, alignment: .leading)
                }
            }
        }
        .padding(.top, 14)
        .onAppear { spotify.attach() }
        .onDisappear { spotify.detach() }
    }
}

/// The screen picker and the glance switch, in Settings, Joey.
struct JarvisTVSettings: View {
    @AppStorage(JarvisTV.screenKey) private var screenName = ""
    @AppStorage(JarvisTV.glanceKey) private var glance = false

    var body: some View {
        let names = NSScreen.screens.map(\.localizedName)
        Picker("Open full-screen Joey on", selection: $screenName) {
            Text("The main screen").tag("")
            ForEach(names, id: \.self) { Text($0).tag($0) }
            if !screenName.isEmpty, !names.contains(screenName) {
                Text("\(screenName) (not connected)").tag(screenName)
            }
        }
        Toggle("Show today at a glance, the focus timer and what's playing on standby", isOn: $glance)
        // One projector for desk, wall and movies (Views/Joey/JarvisProjector.swift).
        JarvisProjectorSettings()
        Text("For a TV just for Life Dashboard: plug it in (HDMI) or use it as an AirPlay display, pick it here, and full-screen Joey opens on it in full screen. Standby then works as a wall display. Takes effect next time full-screen Joey opens.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
